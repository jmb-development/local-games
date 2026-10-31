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
        HStack(spacing: 8) {
            Text(HoldEmPresentation.quickRaiseLead(legal))
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                // One line ("Raise to", never "Raise / to"); the chips give up the width instead.
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
            chips
        }
    }

    private var chips: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(HoldEmPresentation.quickRaises(legal, pot: pot), id: \.self) { option in
                    let isAllIn = option.amount >= legal.maxRaiseTo
                    Button { onRaise(option.amount, legal) } label: {
                        VStack(spacing: 0) {
                            // The amount is what matters, so it is the big line; the kind of raise sits under it.
                            Text(HoldEmPresentation.quickRaiseCaption(option, legal: legal))
                                .font(.caption.weight(.heavy))
                                .monospacedDigit()
                                .foregroundStyle(isAllIn ? AnyShapeStyle(Color(buttonPaletteIndex: 0)) : AnyShapeStyle(.primary))
                            Text(option.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fontDesign(.rounded)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        // Plain style with the glass drawn here: the system glass button's padding left too little
                        // room for "pot-size" on a small phone.
                        .contentShape(.rect(cornerRadius: 12))
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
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
