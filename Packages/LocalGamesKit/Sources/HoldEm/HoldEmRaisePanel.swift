#if os(iOS)
import SwiftUI
import AppUI

/// One-tap raise sizes (min, half pot, pot, all-in) as solid crockery capsules, and a button that opens the slider
/// for any other amount. It is one row of the action bar, so it never covers the table or the cards.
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
                .foregroundStyle(AppTheme.Ink.secondary)
                // One line ("Raise to", never "Raise / to"); the chips give up the width instead.
                .lineLimit(1)
                .fixedSize()
                .accessibilityHidden(true)
            chips
        }
    }

    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(HoldEmPresentation.quickRaises(legal, pot: pot), id: \.self) { option in
                let isAllIn = option.amount >= legal.maxRaiseTo
                Button { onRaise(option.amount, legal) } label: {
                    VStack(spacing: 0) {
                        // The amount is what matters, so it is the big line; the kind of raise sits under it.
                        Text(HoldEmPresentation.quickRaiseCaption(option, legal: legal))
                            .font(.caption.weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(isAllIn ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                        Text(option.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .fontDesign(.rounded)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .hudSolid(in: Capsule())
                    .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
                .disabled(isSending)
                .opacity(isSending ? 0.55 : 1)
                .accessibilityLabel(Text(HoldEmPresentation.raiseTitle(legal, amount: option.amount)))
            }
            if legal.maxRaiseTo > legal.minRaiseTo {
                Button(action: onCustom) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .frame(width: 44, height: 44)
                        .hudSolid(in: Circle())
                        .contentShape(.circle)
                }
                .buttonStyle(.pressable)
                .disabled(isSending)
                .accessibilityLabel(Text("Choose an amount"))
            }
        }
    }
}

/// The slider for any raise from the minimum to all-in (snapped to the big blind), with the bounds either side, on
/// a solid crockery capsule. Its confirm button is in the action bar's bottom row.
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
                .foregroundStyle(AppTheme.Ink.secondary)
        } maximumValueLabel: {
            Text("\(legal.maxRaiseTo)").font(.caption2.weight(.semibold)).monospacedDigit()
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .tint(amount >= legal.maxRaiseTo ? AppTheme.Accent.tomato : AppTheme.Accent.terracotta)
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .hudSolid(in: Capsule())
        .sensoryFeedback(.selection, trigger: amount)
        .accessibilityValue(Text(HoldEmPresentation.raiseTitle(legal, amount: amount)))
    }
}
#endif
