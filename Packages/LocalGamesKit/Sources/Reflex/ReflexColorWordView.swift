#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Color Word: a color's name printed in a different color's ink. Tap the INK color among four big swatches.
struct ReflexColorWordView: View {
    let card: Reflex.ColourWordCard
    let status: Reflex.RoundStatus
    let onChoose: (Int) -> Void
    @State private var picked: Int?
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("Tap the color of the INK")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(ReflexText.colourName(card.word).uppercased())
                    .font(.system(size: 76, weight: .black))
                    .foregroundStyle(Color(paletteIndex: card.ink))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .scaleEffect(appeared ? 1 : 0.5)
                    .accessibilityLabel(Text("The word \(ReflexText.colourName(card.word)), printed in \(ReflexText.colourName(card.ink))"))
            }
            .fontDesign(.rounded)
            .padding(.vertical, 30)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            // A dark card in both modes so every ink color (yellow included) reads clearly.
            .background(Color.black.opacity(0.85), in: .rect(cornerRadius: 32, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1.5)
            }

            // Two rows of swatches that grow into the free height (capped for iPad).
            VStack(spacing: 14) {
                ForEach(Array(stride(from: 0, to: card.options.count, by: 2)), id: \.self) { first in
                    HStack(spacing: 14) {
                        ForEach(first..<min(first + 2, card.options.count), id: \.self) { index in
                            swatch(index: index, color: card.options[index])
                        }
                    }
                }
            }
            .frame(maxHeight: 420)
        }
        .frame(maxWidth: 640, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true }
        }
    }

    private func swatch(index: Int, color: Int) -> some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Color(paletteIndex: color).gradient)
            .frame(minHeight: 110, maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                // Small label for color-blind players; the swatch itself is the answer.
                Text(ReflexText.colourName(color))
                    .font(.headline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.readableText(onPaletteIndex: color).opacity(0.85))
                    .padding(14)
            }
            .overlay {
                if picked == index && status != .waiting {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(.white, lineWidth: 5)
                    Image(systemName: status == .out ? "xmark" : "checkmark")
                        .font(.system(size: 48, weight: .black))
                        .foregroundStyle(.white)
                }
            }
            .shadow(color: Color(paletteIndex: color).opacity(0.4), radius: 10, y: 5)
            .contentShape(.rect(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .ignore)
            // Answers on touch-down. One per round: a second quick tap would only earn a
            // "you already answered" toast.
            .modifier(ReflexTouchDown(isEnabled: status == .waiting && picked == nil, pressedScale: 0.93) {
                picked = index
                onChoose(index)
            })
            .accessibilityLabel(Text(ReflexText.colourName(color)))
    }
}
#endif
