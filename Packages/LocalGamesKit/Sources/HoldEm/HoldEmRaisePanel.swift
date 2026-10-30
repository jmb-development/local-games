#if os(iOS)
import SwiftUI
import AppUI

/// Raise sizing: quick buttons, a slider from the minimum raise to all-in, and the confirm button.
struct RaisePanel: View {
    let legal: LegalActions
    let pot: Int
    let bigBlind: Int
    @Binding var value: Double
    let onConfirm: (Int) -> Void

    var body: some View {
        let amount = HoldEmPresentation.snapRaise(value, legal: legal, bigBlind: bigBlind)
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(HoldEmPresentation.quickRaises(legal, pot: pot), id: \.self) { option in
                    Button(option.label) { value = Double(option.amount) }
                        .buttonStyle(.glass)
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            if legal.maxRaiseTo > legal.minRaiseTo {
                Slider(value: $value, in: Double(legal.minRaiseTo)...Double(legal.maxRaiseTo)) {
                    Text("Raise amount")
                } minimumValueLabel: {
                    Text("\(legal.minRaiseTo)").font(.caption2).monospacedDigit()
                } maximumValueLabel: {
                    Text("\(legal.maxRaiseTo)").font(.caption2).monospacedDigit()
                }
                .tint(Color(paletteIndex: 5))
            }
            Button(HoldEmPresentation.raiseTitle(legal, amount: amount)) { onConfirm(amount) }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 5)))
                .contentTransition(.numericText(value: Double(amount)))
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .sensoryFeedback(.selection, trigger: amount)
    }
}
#endif
