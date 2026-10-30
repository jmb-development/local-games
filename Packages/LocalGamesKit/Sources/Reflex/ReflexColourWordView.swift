#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Colour Word: a colour's name printed in a different colour's ink. Tap the INK colour among four big swatches.
struct ReflexColourWordView: View {
    let card: Reflex.ColourWordCard
    let status: Reflex.RoundStatus
    let onChoose: (Int) -> Void
    @State private var picked: Int?
    @State private var appeared = false

    var body: some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text("Tap the colour of the INK")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(ReflexText.colourName(card.word).uppercased())
                    .font(.system(size: 64, weight: .black))
                    .foregroundStyle(Color(paletteIndex: card.ink))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .scaleEffect(appeared ? 1 : 0.5)
                    .accessibilityLabel(Text("The word \(ReflexText.colourName(card.word)), printed in \(ReflexText.colourName(card.ink))"))
            }
            .fontDesign(.rounded)
            .padding(.vertical, 26)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            // A dark card in both modes so every ink colour (yellow included) reads clearly.
            .background(Color.black.opacity(0.85), in: .rect(cornerRadius: 32, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1.5)
            }

            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(card.options.indices, id: \.self) { index in
                    swatch(index: index, colour: card.options[index])
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true }
        }
    }

    private func swatch(index: Int, colour: Int) -> some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Color(paletteIndex: colour).gradient)
            .frame(height: 96)
            .overlay(alignment: .bottomLeading) {
                // Small label for colour-blind players; the swatch itself is the answer.
                Text(ReflexText.colourName(colour))
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.readableText(onPaletteIndex: colour).opacity(0.85))
                    .padding(12)
            }
            .overlay {
                if picked == index && status != .waiting {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(.white, lineWidth: 5)
                    Image(systemName: status == .out ? "xmark" : "checkmark")
                        .font(.system(size: 40, weight: .black))
                        .foregroundStyle(.white)
                }
            }
            .shadow(color: Color(paletteIndex: colour).opacity(0.4), radius: 10, y: 5)
            .contentShape(.rect(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .ignore)
            // Answers on touch-down. One per round: a second quick tap would only earn a
            // "you already answered" toast.
            .modifier(ReflexTouchDown(isEnabled: status == .waiting && picked == nil, pressedScale: 0.93) {
                picked = index
                onChoose(index)
            })
            .accessibilityLabel(Text(ReflexText.colourName(colour)))
    }
}
#endif
