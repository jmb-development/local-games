#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Simon: four color pads. First the sequence flashes (every device animates it from the public sequence,
/// starting when the round appears on screen), then players tap it back. The entry is sent once complete, or
/// at the first wrong color (like real Simon, a mistake ends your go at once).
struct ReflexSimonView: View {
    let sequence: [Int]
    /// False while the sequence is playing.
    let isLive: Bool
    let status: Reflex.RoundStatus
    let onSubmit: ([Int]) -> Void
    /// The view gets a fresh identity each round, so this is when the show started on this device.
    @State private var shownAt = Date()
    @State private var entered: [Int] = []
    @State private var submitted = false
    @State private var pressed: Int?
    @State private var tapCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            progressDots
            // The pads take every point between the dots and the caption. Measured outside the TimelineView,
            // which hands its content no height of its own.
            GeometryReader { geo in
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isLive)) { timeline in
                    let shown = isLive ? pressed : SimonSchedule.litPad(at: timeline.date.timeIntervalSince(shownAt),
                                                                        sequence: sequence)
                    pads(lit: shown, in: geo.size)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            Text(caption)
                .font(.headline)
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .frame(maxHeight: .infinity)
        .sensoryFeedback(.selection, trigger: tapCount)
        .animation(.snappy, value: entered)
        .onChange(of: isLive) { _, _ in
            entered = []
            submitted = false
        }
    }

    private var caption: String {
        if !isLive { return "Watch carefully…" }
        switch status {
        case .waiting: return "Tap the \(sequence.count) colors in order"
        case .answered: return "Perfect memory!"
        case .out: return "Not quite — wait for the next round"
        }
    }

    /// One dot per step: filled as I enter colors (in the color I tapped).
    private var progressDots: some View {
        HStack(spacing: 10) {
            ForEach(sequence.indices, id: \.self) { i in
                Circle()
                    .fill(i < entered.count ? Color(paletteIndex: entered[i]) : Color.secondary.opacity(0.25))
                    .frame(width: 18, height: 18)
                    .overlay { Circle().strokeBorder(.white.opacity(0.6), lineWidth: 2) }
                    .scaleEffect(i == entered.count - 1 ? 1.25 : 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(entered.count) of \(sequence.count) colors entered"))
    }

    /// The 2x2 pads, sized explicitly from the space left under the dots and above the caption (as big a square
    /// as fits, capped for iPad).
    private func pads(lit: Int?, in size: CGSize) -> some View {
        let spacing: CGFloat = 16
        let side = max(0, min(size.width, size.height, 600))
        let padSide = max(0, (side - spacing) / 2)
        return VStack(spacing: spacing) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<2, id: \.self) { column in
                        pad(row * 2 + column, isLit: lit == row * 2 + column)
                            .frame(width: padSide, height: padSide)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func pad(_ pad: Int, isLit: Bool) -> some View {
        RoundedRectangle(cornerRadius: 36, style: .continuous)
            .fill(Color(paletteIndex: pad).gradient)
            .brightness(isLit ? 0.25 : 0)
            .opacity(isLit ? 1 : 0.45)
            .scaleEffect(isLit && !reduceMotion ? 1.06 : 1)
            .shadow(color: isLit ? Color(paletteIndex: pad) : .clear, radius: isLit ? 22 : 0)
            .overlay {
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .strokeBorder(.white.opacity(isLit ? 0.9 : 0.3), lineWidth: isLit ? 5 : 2)
            }
            .animation(.easeOut(duration: 0.12), value: isLit)
            .contentShape(.rect(cornerRadius: 36, style: .continuous))
            // Pads register on touch-down, so a quick run of colors never waits on finger lifts.
            .modifier(ReflexTouchDown(isEnabled: isLive && status == .waiting && !submitted, pressedScale: 0.93) {
                press(pad)
            })
            .accessibilityLabel(Text(ReflexText.colourName(pad)))
    }

    private func press(_ pad: Int) {
        guard isLive, status == .waiting, !submitted, entered.count < sequence.count else { return }
        entered.append(pad)
        tapCount += 1
        pressed = pad
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            if pressed == pad { pressed = nil }
        }
        let wentWrong = entered != Array(sequence.prefix(entered.count))
        if wentWrong || entered.count == sequence.count {
            submitted = true
            onSubmit(entered)
        }
    }
}
#endif
