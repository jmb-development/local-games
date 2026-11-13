#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Color Word: a color's name chalked on a slate in a different color's ink (the dark slate lets every ink, yellow
/// included, read). Tap the ink color among four glazed swatches, each with its name on a chalk label for
/// color-blind players.
struct ReflexColorWordView: View {
    let card: Reflex.ColourWordCard
    let status: Reflex.RoundStatus
    /// My palette index (the ring round the swatch I picked).
    let myColor: Int
    let onChoose: (Int) -> Void
    @State private var picked: Int?

    var body: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            ReflexSlate {
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text("Tap the color of the ink")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(KitchenPalette.chalk.color.opacity(0.75))
                    Text(ReflexText.colourName(card.word).uppercased())
                        .font(.system(size: 68, weight: .heavy, design: .rounded))
                        .foregroundStyle(ReflexLook.ink(card.ink).color)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .accessibilityLabel(Text("The word \(ReflexText.colourName(card.word)), printed in \(ReflexText.colourName(card.ink))"))
                }
                .padding(.vertical, AppTheme.Spacing.xs)
            }

            // Two rows of swatches that grow into the free height (capped for iPad).
            VStack(spacing: AppTheme.Spacing.m) {
                ForEach(Array(stride(from: 0, to: card.options.count, by: 2)), id: \.self) { first in
                    HStack(spacing: AppTheme.Spacing.m) {
                        ForEach(first..<min(first + 2, card.options.count), id: \.self) { index in
                            swatch(index: index, color: card.options[index])
                        }
                    }
                }
            }
            .frame(maxHeight: 420)
        }
        .frame(maxWidth: 640, maxHeight: .infinity)
        .animation(AppTheme.Motion.setDown, value: status)
    }

    private func swatch(index: Int, color: Int) -> some View {
        let isPicked = picked == index
        let isEnabled = status == .waiting && picked == nil
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        return ReflexTile(fill: ReflexLook.ink(color).color, edge: ReflexLook.glazeEdge(color).color,
                          shape: shape, pressed: isPicked, lift: 6) {
            // Small label for color-blind players; the swatch itself is the answer.
            Text(ReflexText.colourName(color))
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.onFill)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .background(KitchenPalette.chalk.color, in: .capsule)
                .padding(AppTheme.Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .overlay {
            if isPicked {
                RoundedRectangle(cornerRadius: AppTheme.Radius.card + AppTheme.Stroke.selectedOffset, style: .continuous)
                    .strokeBorder(Color(buttonPaletteIndex: myColor), lineWidth: AppTheme.Stroke.selected + 1)
                    .padding(-(AppTheme.Stroke.selectedOffset + AppTheme.Stroke.selected))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPicked, status != .waiting {
                ReflexVerdictBadge(correct: status != .out, size: 34)
                    .offset(x: 8, y: -8)
            }
        }
        .opacity(isEnabled || isPicked ? 1 : 0.7)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        // Answers on touch-down. One per round: a second quick tap would only earn a "you already answered" toast.
        .modifier(ReflexTouchDown(isEnabled: isEnabled) {
            picked = index
            onChoose(index)
        })
        .accessibilityLabel(Text(ReflexText.colourName(color)))
    }
}
#endif
