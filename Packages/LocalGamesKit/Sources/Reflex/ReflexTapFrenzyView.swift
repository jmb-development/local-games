#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Tap Frenzy: one giant button and a giant counter for 5 seconds. Taps are counted on the device and sent in
/// batches (`TapBatcher`, at most every 0.3 s) with a final flush when time is up.
struct ReflexTapFrenzyView: View {
    let isLive: Bool
    /// Length of the tapping window in seconds.
    let duration: TimeInterval
    /// The count the host has accepted.
    let confirmed: Int
    let onProgress: (Int) -> Void
    /// The view gets a fresh identity each round, so this is when the window opened on this device.
    @State private var start = Date()
    @State private var batcher = TapBatcher()
    @State private var ripple = 0

    var body: some View {
        let tint = Color(paletteIndex: Reflex.MicroGame.tapFrenzy.paletteIndex)
        TimelineView(.periodic(from: start, by: 0.1)) { timeline in
            let isOpen = isLive && timeline.date.timeIntervalSince(start) < duration
            VStack(spacing: 22) {
                VStack(spacing: 0) {
                    Text("\(max(batcher.count, confirmed))")
                        .font(.system(size: 96, weight: .black))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(batcher.count)))
                        .animation(.snappy(duration: 0.12), value: batcher.count)
                    Text(isOpen ? "taps — keep going!" : "taps — time's up!")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .fontDesign(.rounded)
                .accessibilityElement(children: .combine)

                Button(action: tap) {
                    ZStack {
                        Circle()
                            .fill(tint.gradient)
                            .shadow(color: tint.opacity(0.6), radius: 24, y: 10)
                        Circle()
                            .strokeBorder(.white.opacity(0.5), lineWidth: 6)
                        VStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 64, weight: .bold))
                                .symbolEffect(.bounce, value: ripple)
                            Text(isOpen ? "TAP!" : "STOP")
                                .font(.system(size: 40, weight: .black))
                                .fontDesign(.rounded)
                        }
                        .foregroundStyle(.white)
                    }
                    .frame(maxWidth: 300, maxHeight: 300)
                    .aspectRatio(1, contentMode: .fit)
                    .saturation(isOpen ? 1 : 0.3)
                }
                .buttonStyle(ReflexPressStyle())
                .disabled(!isOpen)
                .accessibilityLabel(Text("Tap"))
            }
        }
        .frame(maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: ripple)
        .task { await flushLoop() }
    }

    private func tap() {
        guard isLive, Date().timeIntervalSince(start) < duration else { return }
        ripple += 1
        if let count = batcher.tap(at: now()) { onProgress(count) }
    }

    /// Sends the unsent taps every batch interval; once the window has closed, the last few go out at once
    /// (one final send) so they reach the host before its grace period ends.
    private func flushLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
            let closed = Date().timeIntervalSince(start) >= duration
            let count = closed ? batcher.flushAll(at: now()) : batcher.flushIfDue(at: now())
            if let count { onProgress(count) }
            if closed && !batcher.hasUnsent { return }
        }
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
}
#endif
