#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Tap Frenzy: one giant button and a giant counter for 5 seconds. Taps are counted on the device and sent in
/// batches (`TapBatcher`, at most every 0.3 s) with a final flush when time is up.
///
/// Every finger's touch-down counts (a `SpatialEventGesture`, not a Button): no waiting for lifts, and
/// drumming with two or more fingers loses nothing when touches overlap.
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
    /// Set by `flushLoop` once the window has closed (the view re-renders on taps and this, not on a timer).
    @State private var closed = false
    /// Fingers currently down; resets by itself when the gesture ends or is cancelled.
    @GestureState private var touches: Set<SpatialEventCollection.Event.ID> = []

    var body: some View {
        let tint = Color(paletteIndex: Reflex.MicroGame.tapFrenzy.paletteIndex)
        let isOpen = isLive && !closed
        let pressed = isOpen && !touches.isEmpty
        VStack(spacing: 22) {
            VStack(spacing: 0) {
                Text("\(max(batcher.count, confirmed))")
                    .font(.system(size: 112, weight: .black))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(batcher.count)))
                    .animation(.snappy(duration: 0.12), value: batcher.count)
                Text(isOpen ? "taps — keep going!" : "taps — time's up!")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .fontDesign(.rounded)
            .accessibilityElement(children: .combine)

            // As big a circle as the space under the counter allows (capped for iPad): the whole thing is the target.
            GeometryReader { geo in
                let side = max(0, min(geo.size.width, geo.size.height, 520))
                button(tint: tint, isOpen: isOpen, pressed: pressed, side: side)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: ripple)
        .task { await flushLoop() }
    }

    private func button(tint: Color, isOpen: Bool, pressed: Bool, side: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(tint.gradient)
                .shadow(color: tint.opacity(0.6), radius: 24, y: 10)
            Circle()
                .strokeBorder(.white.opacity(0.5), lineWidth: 6)
            VStack(spacing: 6) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: side * 0.24, weight: .bold))
                    .symbolEffect(.bounce, value: ripple)
                Text(isOpen ? "TAP!" : "STOP")
                    .font(.system(size: side * 0.15, weight: .black))
                    .fontDesign(.rounded)
            }
            .foregroundStyle(.white)
        }
        .frame(width: side, height: side)
        .saturation(isOpen ? 1 : 0.3)
        .scaleEffect(pressed ? 0.93 : 1)
        .brightness(pressed ? 0.06 : 0)
        .animation(.spring(response: 0.15, dampingFraction: 0.6), value: pressed)
        .contentShape(.circle)
        .gesture(
            SpatialEventGesture()
                .updating($touches) { events, touches, _ in
                    for event in events {
                        if event.phase == .active {
                            // A finger we have not seen yet: its touch-down is one tap.
                            if touches.insert(event.id).inserted { tap() }
                        } else {
                            touches.remove(event.id)
                        }
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Tap"))
        .accessibilityAction { tap() }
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
            let isOver = Date().timeIntervalSince(start) >= duration
            if isOver && !closed { closed = true }
            let count = isOver ? batcher.flushAll(at: now()) : batcher.flushIfDue(at: now())
            if let count { onProgress(count) }
            if isOver && !batcher.hasUnsent { return }
        }
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
}
#endif
