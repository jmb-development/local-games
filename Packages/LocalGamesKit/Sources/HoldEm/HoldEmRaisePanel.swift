#if os(iOS)
import SwiftUI
import AppUI

/// One-tap raise sizes (min, half pot, pot, all-in) and a button that opens the slider for any other amount.
/// It is one row of the action bar, so it never covers the table or the cards.
struct QuickRaiseRow: View {
    let legal: LegalActions
    let pot: Int
    let isSending: Bool
    /// A size was tapped (all-in is confirmed by the action bar).
    let onRaise: (Int, LegalActions) -> Void
    /// The slider button was tapped.
    let onCustom: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(HoldEmPresentation.quickRaises(legal, pot: pot), id: \.self) { option in
                    Button { onRaise(option.amount, legal) } label: {
                        VStack(spacing: 0) {
                            Text(option.label)
                                .font(.caption.weight(.bold))
                            Text(HoldEmPresentation.quickRaiseCaption(option, legal: legal))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .fontDesign(.rounded)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .tint(option.amount >= legal.maxRaiseTo ? Color(paletteIndex: 0) : Color(paletteIndex: 5))
                    .disabled(isSending)
                    .accessibilityLabel(Text(HoldEmPresentation.raiseTitle(legal, amount: option.amount)))
                }
                if legal.maxRaiseTo > legal.minRaiseTo {
                    Button("Choose an amount", systemImage: "slider.horizontal.3", action: onCustom)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .disabled(isSending)
                }
            }
        }
    }
}

/// The slider for any raise from the minimum to all-in (snapped to the big blind), with the bounds either side.
/// Its confirm button is in the action bar's bottom row.
struct RaiseSlider: View {
    let legal: LegalActions
    let bigBlind: Int
    @Binding var value: Double

    var body: some View {
        let amount = HoldEmPresentation.snapRaise(value, legal: legal, bigBlind: bigBlind)
        Slider(value: $value, in: Double(legal.minRaiseTo)...Double(max(legal.maxRaiseTo, legal.minRaiseTo + 1))) {
            Text("Raise amount")
        } minimumValueLabel: {
            Text("\(legal.minRaiseTo)").font(.caption2.weight(.semibold)).monospacedDigit()
        } maximumValueLabel: {
            Text("\(legal.maxRaiseTo)").font(.caption2.weight(.semibold)).monospacedDigit()
        }
        .tint(Color(paletteIndex: 5))
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular, in: .capsule)
        .sensoryFeedback(.selection, trigger: amount)
        .accessibilityValue(Text(HoldEmPresentation.raiseTitle(legal, amount: amount)))
    }
}
#endif
