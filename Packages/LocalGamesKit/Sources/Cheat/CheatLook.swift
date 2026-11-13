#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

// MARK: - Warm Kitchen card table
//
// A flax linen cloth with a faint blue gingham check on a wooden kitchen table (docs/ART_DIRECTION.md 9, "Card
// games"; gingham at 10% is this screen's one pattern). World colours: they stay the same in dark mode, and
// everything written on the table sits on crockery plates that follow the shell.

enum CheatLook {
    static let table = CardTableStyle(
        cloth: KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.24).color,
        clothShade: KitchenPalette.linen.mixed(with: KitchenPalette.woodLight, amount: 0.4).color,
        clothLight: KitchenPalette.linen.mixed(with: KitchenPalette.chalk, amount: 0.6).color,
        stitch: KitchenPalette.woodDark.color,
        check: KitchenPalette.ginghamBlue.color,
        stripe: nil,
        wood: KitchenPalette.woodLight.color,
        woodShade: KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55).color,
        grain: KitchenPalette.woodDark.color,
        woodLight: KitchenPalette.woodRaw.color,
        shadow: AppTheme.Shadow.warm)

    /// A bluff caught: tomato, the destructive accent (never a player colour).
    static let bluff = AppTheme.Accent.tomato
    /// The truth: sage, the success accent.
    static let truth = AppTheme.Accent.sage
}

// MARK: - Turn line

/// The one-line "whose turn" status on solid crockery: cream with ink and the current player's avatar; painted in
/// my deep colour when it is about me (its symbol bounces and a light tap plays as that starts).
struct TurnLine: View {
    let text: String
    let isMyTurn: Bool
    /// My deep colour, used when it is about me.
    let tint: Color
    let systemImage: String
    /// The player the line is about, when it is someone else.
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

/// A small cream plate under a pile saying what it is.
struct PileTag<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs + 2) { content }
            .font(.subheadline.weight(.bold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: 30)
            .hudSolid(in: Capsule())
    }
}

/// What just happened, with the player's avatar, on a cream plate at the near edge of the cloth. A play someone
/// called Cheat on carries a raised-hand mark.
struct EventPlate: View {
    let text: String
    let actor: PlayerInfo?
    var wasCalled = false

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
            if wasCalled {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(CheatLook.bluff)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, actor == nil ? AppTheme.Spacing.m : AppTheme.Spacing.xs)
        .padding(.trailing, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 42)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .opacity(text.isEmpty ? 0 : 1)
        .animation(AppTheme.Motion.state, value: wasCalled)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The place card beside the pile naming the rank everyone must claim: "NOW PLAYING  7  Sevens", or "CLAIMED"
/// while a play is being judged, with the challenge countdown ring pinned to its corner.
struct RankPlate: View {
    let rank: Rank
    let isClaim: Bool
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Text(isClaim ? "Claimed" : "Now playing")
                .textRole(.eyebrow)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(rank.short)
                .font(.system(size: Swift.min(54, height * 0.42), weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText())
                .lineLimit(1)
            Text(rank.pluralName)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, AppTheme.Spacing.xs)
        .frame(width: width, height: height)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: .contact)
        .animation(AppTheme.Motion.setDown, value: rank)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text((isClaim ? "Claimed " : "Now playing ") + rank.pluralName))
    }
}

/// The cards of the play being judged, set apart on top of the pile: face down, slightly fanned, with the
/// player's avatar at their corner. They are squared into the pile when nobody calls.
struct ClaimCluster: View {
    let count: Int
    let player: PlayerInfo?
    let size: CardSize

    var body: some View {
        let spread = Swift.min(Double(count - 1), 3)
        ZStack {
            ForEach(0..<count, id: \.self) { i in
                let t = count > 1 ? Double(i) / Double(count - 1) : 0.5
                CardBackView(size: size)
                    .rotationEffect(.degrees(-4 * spread / 2 + t * 4 * spread + 6), anchor: .bottom)
                    .offset(x: CGFloat(t - 0.5) * size.width * 0.18 * CGFloat(spread))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let player {
                PlayerAvatarView(player: player, size: 26)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 26)
                    .offset(x: 10, y: 8)
            }
        }
        .shadow(color: AppTheme.Shadow.warm.opacity(0.22), radius: 4, x: 0, y: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(count == 1 ? "The last play, 1 card" : "The last play, \(count) cards"))
    }
}

/// The challenge window's countdown. The host sends the window length once; the ring counts down locally
/// from when this view appeared (re-created per play via `.id`).
struct ChallengeCountdown: View {
    let seconds: Int
    var size: CGFloat = 44
    @State private var start = Date()

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: Double(seconds) - timeline.date.timeIntervalSince(start),
                          total: Double(seconds), size: size, tint: AppTheme.accent)
        }
        .frame(width: size, height: size)
        .background(AppTheme.Surface.card, in: .circle)
        .elevation(.contact)
    }
}
#endif
