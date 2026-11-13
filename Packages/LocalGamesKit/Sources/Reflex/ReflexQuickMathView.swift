#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Quick Math: the sum chalked on a slate, and four big glazed tiles with the answers in ink. One wrong tap and
/// you're out for the round. The tile I tap sinks at once and keeps a ring in my colour.
struct ReflexQuickMathView: View {
    let question: String
    let options: [Int]
    let status: Reflex.RoundStatus
    /// My palette index (the ring round the tile I picked).
    let myColor: Int
    let onChoose: (Int) -> Void
    @State private var picked: Int?

    var body: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            ReflexSlate {
                Text("\(question) = ?")
                    .font(.system(size: 60, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(KitchenPalette.chalk.color)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .accessibilityLabel(Text("What is \(spoken(question))?"))
            }
            // Two rows that grow into the free height (capped, so the tiles stay tiles on iPad).
            VStack(spacing: AppTheme.Spacing.m) {
                ForEach(Array(stride(from: 0, to: options.count, by: 2)), id: \.self) { first in
                    HStack(spacing: AppTheme.Spacing.m) {
                        ForEach(first..<min(first + 2, options.count), id: \.self) { index in
                            answerTile(index)
                        }
                    }
                }
            }
            .frame(maxHeight: 420)
        }
        .frame(maxWidth: 640, maxHeight: .infinity)
        .animation(AppTheme.Motion.setDown, value: status)
    }

    /// A glazed answer tile that answers on touch-down. One answer per round: a second quick tap would only earn a
    /// "you already answered" toast.
    private func answerTile(_ index: Int) -> some View {
        let isPicked = picked == index
        let isEnabled = status == .waiting && picked == nil
        let glaze = ReflexLook.answerGlaze(index)
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        return ReflexTile(fill: glaze.color, edge: glaze.mixed(with: KitchenPalette.contact, amount: 0.3).color,
                          shape: shape, pressed: isPicked, lift: 6) {
            Text("\(options[index])")
                .font(.system(size: 52, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .foregroundStyle(AppTheme.Ink.onFill)
                .padding(.horizontal, AppTheme.Spacing.m)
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
        .modifier(ReflexTouchDown(isEnabled: isEnabled) {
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
