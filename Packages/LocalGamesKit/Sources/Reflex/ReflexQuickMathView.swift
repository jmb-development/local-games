#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Quick Math: a big sum and four huge answer buttons. One wrong tap and you're out for the round.
struct ReflexQuickMathView: View {
    let question: String
    let options: [Int]
    let status: Reflex.RoundStatus
    let onChoose: (Int) -> Void
    @State private var picked: Int?
    @State private var appeared = false

    /// Bright, distinct button colors that all carry white text well.
    private static let buttonPalette = [1, 4, 6, 7]

    var body: some View {
        VStack(spacing: 20) {
            Text("\(question) = ?")
                .font(.system(size: 72, weight: .black))
                .fontDesign(.rounded)
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular.tint(Color(paletteIndex: Reflex.MicroGame.quickMath.paletteIndex).opacity(0.25)),
                             in: .rect(cornerRadius: 32))
                .scaleEffect(appeared ? 1 : 0.6)
                .accessibilityLabel(Text("What is \(spoken(question))?"))
            // Two rows that grow into the free height (capped, so the buttons stay buttons on iPad).
            GlassEffectContainer(spacing: 14) {
                VStack(spacing: 14) {
                    ForEach(Array(stride(from: 0, to: options.count, by: 2)), id: \.self) { first in
                        HStack(spacing: 14) {
                            ForEach(first..<min(first + 2, options.count), id: \.self) { index in
                                answerTile(index)
                            }
                        }
                    }
                }
                .frame(maxHeight: 420)
            }
        }
        .frame(maxWidth: 640, maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true }
        }
    }

    /// A big glass answer tile (rounder than a card, in the look of `.bigPrimary`) that answers on touch-down. One answer per round:
    /// a second quick tap would only earn a "you already answered" toast.
    private func answerTile(_ index: Int) -> some View {
        let isEnabled = status == .waiting
        let tint = Color(paletteIndex: Self.buttonPalette[index % Self.buttonPalette.count])
        return Text("\(options[index])")
            .font(.system(size: 56, weight: .black))
            .fontDesign(.rounded)
            .monospacedDigit()
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
            .contentShape(.rect(cornerRadius: 40))
            .glassEffect(.regular.tint(isEnabled ? tint : Color.gray), in: .rect(cornerRadius: 40))
            .opacity(isEnabled ? 1 : 0.55)
            .overlay {
                if picked == index && status != .waiting {
                    RoundedRectangle(cornerRadius: 40)
                        .strokeBorder(status == .out ? Color(paletteIndex: 0) : .white, lineWidth: 4)
                }
            }
            .modifier(ReflexTouchDown(isEnabled: isEnabled && picked == nil, pressedScale: 0.94) {
                picked = index
                onChoose(index)
            })
            .accessibilityLabel(Text("\(options[index])"))
    }

    /// "7 − 5" read aloud as "7 minus 5".
    private func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "−", with: "minus")
            .replacingOccurrences(of: "×", with: "times")
            .replacingOccurrences(of: "+", with: "plus")
    }
}
#endif
