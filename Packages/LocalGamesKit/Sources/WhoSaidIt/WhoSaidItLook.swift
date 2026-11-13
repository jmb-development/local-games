#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - Warm Kitchen look for Who Said It?
//
// Answers are written on index cards (the kind a recipe goes on) and passed round a wooden kitchen table. The
// cards and the table are world objects in `KitchenPalette` colours, so they stay the same in dark mode; every
// plate of text on the table is cream crockery from the shell. Text never sits on the wood itself. The table is
// drawn once per size.

enum WhoLook {
    /// Index card stock.
    static let card = KitchenPalette.cardStock
    /// The card's printed header rule.
    static let rule = AppTheme.Accent.terracotta
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55)
    static let grain = KitchenPalette.woodDark
    /// An index card's corner.
    static let cardRadius: CGFloat = AppTheme.Radius.tiny
}

// MARK: - Table

/// The wooden kitchen table: boards with seams, slow grain and window light on the far side.
struct WhoTableTop: View, Equatable {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [WhoLook.wood.color, WhoLook.wood.mixed(with: WhoLook.woodShade, amount: 0.5).color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            let plank: CGFloat = 76
            var top: CGFloat = -30
            var board = 0
            while top < size.height {
                for k in 0..<7 {
                    let y0 = top + 6 + CGFloat(k) * (plank - 12) / 6
                    let phase = Double(board * 5 + k) * 1.91
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width + 12 {
                        let wave = sin(Double(x) / 64 + phase) * 1.5 + sin(Double(x) / 19 + phase * 2) * 0.5
                        line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                        x += 12
                    }
                    ctx.stroke(line, with: .color(WhoLook.grain.color.opacity(k % 3 == 0 ? 0.15 : 0.08)),
                               lineWidth: k % 3 == 0 ? 1.2 : 0.7)
                }
                let seam = top + plank
                ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                         with: .color(WhoLook.grain.color.opacity(0.45)))
                ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                         with: .color(KitchenPalette.woodRaw.color.opacity(0.35)))
                top = seam
                board += 1
            }
            ctx.fill(Path(rect), with: .radialGradient(
                Gradient(colors: [KitchenPalette.window.color.opacity(0.28), KitchenPalette.window.color.opacity(0)]),
                center: CGPoint(x: size.width * 0.8, y: 0), startRadius: 0, endRadius: max(size.width, size.height) * 0.8))
        }
        .accessibilityHidden(true)
    }
}

/// The table behind the stage, its corners rounded where it meets the shell.
struct WhoTableBackground: View {
    var body: some View {
        WhoTableTop()
            .equatable()
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            .padding(.horizontal, -6)
            .ignoresSafeArea(edges: .horizontal)
    }
}

// MARK: - Index card

/// An index card on the table: card stock, a printed header line in terracotta, a soft shadow and a slight tilt,
/// as if it had just been put down. Paper, so it stays cream with dark ink in dark mode too.
///
///     IndexCard(header: "The best thing I ate this month") { Text(answer).font(…) }
struct IndexCard<Content: View>: View {
    /// Small text above the rule (the prompt, "Your answer"…).
    var header: String?
    /// SF Symbol before the header.
    var headerSymbol: String?
    /// Degrees.
    var tilt: Double = 0
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WhoLook.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            if let header {
                HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xxs + 2) {
                    if let headerSymbol {
                        Image(systemName: headerSymbol)
                            .foregroundStyle(WhoLook.rule)
                    }
                    Text(header)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
            }
            VStack(spacing: 2) {
                Rectangle().fill(WhoLook.rule.opacity(0.55)).frame(height: 1.5)
                Rectangle().fill(WhoLook.rule.opacity(0.3)).frame(height: 1)
            }
            .accessibilityHidden(true)
            content
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.top, AppTheme.Spacing.xxs)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WhoLook.card.color, in: shape)
        .overlay { shape.strokeBorder(KitchenPalette.contact.color.opacity(0.14), lineWidth: AppTheme.Stroke.hairline) }
        .shadow(color: AppTheme.Shadow.warm.opacity(0.35), radius: 6, y: 4)
        .shadow(color: AppTheme.Shadow.warm.opacity(0.15), radius: 1, y: 1)
        .rotationEffect(.degrees(tilt))
        .environment(\.colorScheme, .light)
    }
}

/// An answer in serif, after an opening quote mark.
struct QuotedAnswer: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xs) {
            Image(systemName: "quote.opening")
                .font(.title3.weight(.bold))
                .foregroundStyle(WhoLook.rule.opacity(0.85))
                .accessibilityHidden(true)
            Text(text)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Plates and lines

/// A cream crockery plate for text that sits on the table.
struct WhoPlate<Content: View>: View {
    var radius: CGFloat = AppTheme.Radius.tile
    var padding: CGFloat = AppTheme.Spacing.s
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity)
            .cardSurface(radius: radius)
    }
}

/// The status on solid crockery: cream with ink, or painted in my deep colour when something is mine to do
/// (with a bounce of its symbol and a light tap).
struct WhoStatusLine: View {
    let text: String
    let systemImage: String
    let emphasised: Bool
    let tint: Color
    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: emphasised)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(emphasised ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous), tint: emphasised ? tint : nil)
        .animation(AppTheme.Motion.state, value: emphasised)
        .sensoryFeedback(.impact(weight: .light), trigger: emphasised) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Who the table is waiting for: everyone still playing as a small avatar, done ones with a sage tick and the
/// rest faded, plus "3 of 5 done". Replaces a bare count, so it is obvious who to nudge on the call.
struct DoneRow: View {
    let players: [PlayerInfo]
    let done: [PlayerID]
    let text: String

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            HStack(spacing: -6) {
                ForEach(players) { player in
                    let isDone = done.contains(player.id)
                    PlayerAvatarView(player: player, size: 28)
                        .overlay { Circle().strokeBorder(AppTheme.Surface.card, lineWidth: 2) }
                        .overlay(alignment: .bottomTrailing) {
                            if isDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 7, weight: .heavy))
                                    .foregroundStyle(AppTheme.Label.onSage)
                                    .frame(width: 13, height: 13)
                                    .background(AppTheme.Accent.sage, in: .circle)
                                    .overlay { Circle().strokeBorder(AppTheme.Surface.card, lineWidth: 1) }
                                    .offset(x: 2, y: 2)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .opacity(isDone ? 1 : 0.45)
                        .zIndex(isDone ? 1 : 0)
                }
            }
            Text(text)
                .textRole(.chip)
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(minHeight: 44)
        .hudSolid(in: Capsule())
        .animation(AppTheme.Motion.setDown, value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}
#endif
