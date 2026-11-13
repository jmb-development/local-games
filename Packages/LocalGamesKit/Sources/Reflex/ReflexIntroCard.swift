#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// "Next up": a cream card set down on the board with the micro-game's saucer, its name (the screen's one serif
/// moment), how to play, and a rim band in the game's colour. No idle motion: the card lands once and stays still
/// so it can be read.
struct ReflexIntroCard: View {
    let game: Reflex.MicroGame
    let round: Int
    let totalRounds: Int

    var body: some View {
        let tint = Color(adaptivePaletteIndex: game.paletteIndex)
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
        VStack(spacing: AppTheme.Spacing.m) {
            SaucerTile(systemImage: game.symbol, tint: tint, size: 72)
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(round >= totalRounds ? "Final round" : "Round \(round) of \(totalRounds)")
                    .textRole(.eyebrow)
                Text(game.title)
                    .textRole(.displayLarge)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(game.howTo)
                .font(.body)
                .foregroundStyle(AppTheme.Ink.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppTheme.Spacing.xl)
        .padding(.top, AppTheme.Spacing.xl)
        .padding(.bottom, AppTheme.Spacing.xl + AppTheme.Spacing.xs)
        .frame(maxWidth: 480)
        .background(AppTheme.Surface.card, in: shape)
        .overlay(alignment: .bottom) {
            // The game's colour as a 4 pt rim band along the bottom edge.
            Capsule()
                .fill(tint)
                .frame(height: 4)
                .padding(.horizontal, AppTheme.Radius.sheet * 0.8)
                .padding(.bottom, AppTheme.Spacing.xs)
                .accessibilityHidden(true)
        }
        .glazeFinish(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.lifted)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
#endif
