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
            // Written on the tablecloth, so in the table's fixed ink.
            Text(HoldEmPresentation.quickRaiseLead(legal))
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(HoldEmLook.ink.color)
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

/// Any raise from the minimum to all-in (snapped to the big blind), sized by pushing a stack of stakes along a
/// groove: drag (or tap) anywhere on it. The stack grows from one piece at the minimum to six at all-in, the groove
/// fills behind it, and a selection tick plays at each step; the bounds sit either end. On a solid crockery capsule;
/// its confirm button ("Raise to 120") is in the action bar's bottom row. VoiceOver adjusts it a big blind at a time.
struct StackSlider: View {
    let legal: LegalActions
    let bigBlind: Int
    @Binding var value: Double

    private static let thumb: CGFloat = 24

    var body: some View {
        let low = Double(legal.minRaiseTo), high = Double(max(legal.maxRaiseTo, legal.minRaiseTo + 1))
        let amount = HoldEmPresentation.snapRaise(value, legal: legal, bigBlind: bigBlind)
        let fraction = min(1, max(0, (Double(amount) - low) / (high - low)))
        let isAllIn = amount >= legal.maxRaiseTo
        HStack(spacing: AppTheme.Spacing.xs) {
            bound(legal.minRaiseTo)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let x = Self.thumb / 2 + (w - Self.thumb) * fraction
                let groove = h * 0.7
                ZStack(alignment: .topLeading) {
                    Capsule()
                        .fill(AppTheme.Surface.oat)
                        .frame(width: w, height: 8)
                        .position(x: w / 2, y: groove)
                    Capsule()
                        .fill(isAllIn ? AppTheme.Accent.tomato : AppTheme.Accent.terracotta)
                        .frame(width: max(8, x), height: 8)
                        .position(x: max(8, x) / 2, y: groove)
                    let pieces = HoldEmPresentation.sliderStack(amount: amount, fraction: fraction)
                    let stackHeight = StakeArt.stackHeight(pieces, width: Self.thumb - 4)
                    StakeStackView(pieces: pieces, width: Self.thumb - 4)
                        .position(x: x, y: groove + 4 - stackHeight / 2)
                        .animation(.snappy(duration: 0.18), value: pieces)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let f = (drag.location.x - Self.thumb / 2) / max(1, w - Self.thumb)
                    value = low + min(1, max(0, Double(f))) * (high - low)
                })
            }
            bound(legal.maxRaiseTo)
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .hudSolid(in: Capsule())
        .sensoryFeedback(.selection, trigger: amount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Raise amount"))
        .accessibilityValue(Text(HoldEmPresentation.raiseTitle(legal, amount: amount)))
        .accessibilityAdjustableAction { direction in
            let step = max(1, bigBlind)
            switch direction {
            case .increment: value = Double(min(legal.maxRaiseTo, amount + step))
            case .decrement: value = Double(max(legal.minRaiseTo, amount - step))
            @unknown default: break
            }
        }
    }

    private func bound(_ amount: Int) -> some View {
        Text("\(amount)")
            .font(.caption2.weight(.semibold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(AppTheme.Ink.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}
#endif
