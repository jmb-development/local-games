#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

// MARK: - Warm Kitchen card table
//
// A flax linen cloth (linen warmed toward raw wood, so cream card stock stands off it) with terracotta tea-towel
// bands, on a wooden kitchen table (docs/ART_DIRECTION.md 9, "Card games"). World colours: they stay the same in
// dark mode, and everything written on the table sits on crockery plates that follow the shell.

enum CrazyEightsLook {
    static let table = CardTableStyle(
        cloth: KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.3).color,
        clothShade: KitchenPalette.linen.mixed(with: KitchenPalette.woodLight, amount: 0.42).color,
        clothLight: KitchenPalette.linen.mixed(with: KitchenPalette.chalk, amount: 0.6).color,
        stitch: KitchenPalette.woodDark.color,
        check: nil,
        stripe: KitchenPalette.terracottaPot.color,
        wood: KitchenPalette.woodLight.color,
        woodShade: KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55).color,
        grain: KitchenPalette.woodDark.color,
        woodLight: KitchenPalette.woodRaw.color,
        shadow: AppTheme.Shadow.warm)
}

// MARK: - Turn line

/// The one-line "whose turn" status on solid crockery: cream with ink, the current player's avatar beside it;
/// painted in my deep colour on my turn (its symbol bounces and a light tap plays as the turn arrives).
struct TurnLine: View {
    let text: String
    let isMyTurn: Bool
    /// My deep colour, used when it is my turn.
    let tint: Color
    let systemImage: String
    /// Whose turn it is, when it is someone else's.
    var player: PlayerInfo?

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let player, !isMyTurn {
                PlayerAvatarView(player: player, size: 24)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: systemImage)
                    .symbolEffect(.bounce, value: isMyTurn)
                    .contentTransition(.symbolEffect(.replace))
            }
            SwapText(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.leading, player != nil && !isMyTurn ? AppTheme.Spacing.xs : AppTheme.Spacing.m)
        .padding(.trailing, AppTheme.Spacing.m)
        .frame(minHeight: 40)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .sensoryFeedback(.impact(weight: .light), trigger: isMyTurn) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Things on the cloth

/// The chosen suit after an 8: a glazed crockery coaster on the cloth with the suit in card ink. It is set down
/// with a settle and its symbol bounces once whenever the suit changes.
struct SuitToken: View {
    let suit: Suit
    var diameter: CGFloat = 48

    var body: some View {
        Image(systemName: suit.systemImageName)
            .font(.system(size: diameter * 0.5, weight: .bold))
            .foregroundStyle(suit.color)
            .symbolEffect(.bounce, value: suit)
            .frame(width: diameter, height: diameter)
            .background(KitchenPalette.chalk.color, in: .circle)
            .glazeFinish(Circle())
            .overlay { Circle().strokeBorder(suit.color.opacity(0.5), lineWidth: 2).padding(3) }
            .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.25), lineWidth: 1) }
            .shadow(color: AppTheme.Shadow.warm.opacity(0.3), radius: 3, x: 0, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Suit is now \(suit.name)"))
    }
}

/// A small plate under a pile saying what it is, or what to do with it: cream crockery with ink, or painted
/// terracotta when it is the thing to tap now.
struct PileTag<Content: View>: View {
    var isCallToAction = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs + 2) { content }
            .font(.subheadline.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isCallToAction ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: 30)
            .hudSolid(in: Capsule(), tint: isCallToAction ? AppTheme.Accent.terracotta : nil)
    }
}

/// "Ava played 8♠ and chose ♥" with the actor's avatar, on a cream plate at the near edge of the cloth.
struct EventPlate: View {
    let text: String
    let actor: PlayerInfo?

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let actor {
                PlayerAvatarView(player: actor, size: 26)
                    .playerMark(colorIndex: actor.colorIndex, avatarSize: 26)
            }
            SwapText(text)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, actor == nil ? AppTheme.Spacing.m : AppTheme.Spacing.xs)
        .padding(.trailing, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 42)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .opacity(text.isEmpty ? 0 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
#endif
