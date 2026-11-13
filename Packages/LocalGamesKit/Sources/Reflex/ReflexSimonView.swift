#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Simon: four glazed pads on the board, each with its own shape (circle, square, triangle, diamond) so colour is
/// never the only cue. First the sequence plays (every device animates it from the public sequence, starting when
/// the round appears on screen): the lit pad glows to full glaze and rises off the board. Then players tap it back;
/// a pad sinks and lights the instant it is touched, with a selection tick. The entry is sent once complete, or at
/// the first wrong color (like real Simon, a mistake ends your go at once).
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            progressBeads
            // The pads take every point between the beads and the caption. Measured outside the TimelineView,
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
            ReflexTag(text: caption, systemImage: isLive ? "hand.tap.fill" : "eye.fill")
        }
        .frame(maxHeight: .infinity)
        .animation(AppTheme.Motion.setDown, value: entered)
        .onChange(of: isLive) { _, _ in
            entered = []
            submitted = false
        }
    }

    private var caption: String {
        if !isLive { return "Watch carefully" }
        switch status {
        case .waiting: return submitted ? "Got it" : "Tap the \(sequence.count) colors in order"
        case .answered: return "All in the right order"
        case .out: return "Wrong color, wait for the next round"
        }
    }

    /// One ceramic bead per step: filled as I enter colors (in the color I tapped, with its shape).
    private var progressBeads: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            ForEach(sequence.indices, id: \.self) { i in
                let filled = i < entered.count
                ZStack {
                    Circle()
                        .fill(filled ? ReflexLook.glaze(entered[i]).color : KitchenPalette.stoneware.color)
                    if filled {
                        Image(systemName: PlayerTint.markSymbol(forIndex: entered[i]))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(KitchenPalette.chalk.color)
                    }
                }
                .overlay { Circle().strokeBorder(ReflexLook.tileEdge.color.opacity(0.6), lineWidth: 1) }
                .frame(width: 20, height: 20)
                .scaleEffect(filled && i == entered.count - 1 && !reduceMotion ? 1.15 : 1)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .background(KitchenPalette.chalk.color, in: .capsule)
        .shadow(color: ReflexLook.contact.color.opacity(0.22), radius: 2, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(entered.count) of \(sequence.count) colors entered"))
    }

    /// The 2x2 pads, sized explicitly from the space left under the beads and above the caption (as big a square
    /// as fits, capped for iPad).
    private func pads(lit: Int?, in size: CGSize) -> some View {
        let spacing = AppTheme.Spacing.m
        let side = max(0, min(size.width, size.height, 560))
        let padSide = max(0, (side - spacing) / 2)
        return VStack(spacing: spacing) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<2, id: \.self) { column in
                        pad(row * 2 + column, isLit: lit == row * 2 + column, side: padSide)
                            .frame(width: padSide, height: padSide)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func pad(_ pad: Int, isLit: Bool, side: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card + 4, style: .continuous)
        let isMine = isLive && pressed == pad
        let fill = isLit ? ReflexLook.glaze(pad) : ReflexLook.glazeUnlit(pad)
        return ReflexTile(fill: fill.color, edge: ReflexLook.glazeEdge(pad).color, shape: shape,
                          pressed: isMine, lift: isLit && !isMine ? 9 : 6) {
            ZStack {
                Image(systemName: PlayerTint.markSymbol(forIndex: pad))
                    .font(.system(size: side * 0.2, weight: .bold))
                    .foregroundStyle(KitchenPalette.chalk.color.opacity(isLit ? 0.95 : 0.6))
                if isLit {
                    // A lit pad's chalk rim, on the face itself so it sinks with it.
                    shape.strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: 4)
                }
            }
        }
        .scaleEffect(isLit && !isMine && !reduceMotion ? 1.03 : 1)
        .animation(.easeOut(duration: 0.1), value: isLit)
        .contentShape(.rect)
        // Pads register on touch-down, so a quick run of colors never waits on finger lifts.
        .modifier(ReflexTouchDown(isEnabled: isLive && status == .waiting && !submitted, haptic: false) {
            press(pad)
        })
        .accessibilityLabel(Text(ReflexText.colourName(pad)))
    }

    private func press(_ pad: Int) {
        guard isLive, status == .waiting, !submitted, entered.count < sequence.count else { return }
        ReflexHaptics.select()
        entered.append(pad)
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
