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

    /// Bright, distinct button colours that all carry white text well.
    private static let buttonPalette = [1, 4, 6, 7]

    var body: some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        VStack(spacing: 24) {
            Text("\(question) = ?")
                .font(.system(size: 60, weight: .black))
                .fontDesign(.rounded)
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular.tint(Color(paletteIndex: Reflex.MicroGame.quickMath.paletteIndex).opacity(0.25)),
                             in: .rect(cornerRadius: 32))
                .scaleEffect(appeared ? 1 : 0.6)
                .accessibilityLabel(Text("What is \(spoken(question))?"))
            GlassEffectContainer(spacing: 14) {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(options.indices, id: \.self) { index in
                        Button {
                            // One answer per round: a second quick tap would only earn a "you already answered" toast.
                            guard picked == nil else { return }
                            picked = index
                            onChoose(index)
                        } label: {
                            Text("\(options[index])")
                                .font(.system(size: 44, weight: .black))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, minHeight: 96)
                        }
                        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: Self.buttonPalette[index % Self.buttonPalette.count])))
                        .disabled(status != .waiting)
                        .overlay {
                            if picked == index && status != .waiting {
                                Capsule()
                                    .strokeBorder(status == .out ? Color(paletteIndex: 0) : .white, lineWidth: 4)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true }
        }
    }

    /// "7 − 5" read aloud as "7 minus 5".
    private func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "−", with: "minus")
            .replacingOccurrences(of: "×", with: "times")
            .replacingOccurrences(of: "+", with: "plus")
    }
}
#endif
