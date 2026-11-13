#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Tap Frenzy: a big enamel push button in my own colour on the board, the count on a chalk card above it and a
/// bar that drains over the 5 seconds. Taps are counted on the device and sent in batches (`TapBatcher`, at most
/// every 0.3 s) with a final flush when time is up.
///
/// Every finger's touch-down counts (a `SpatialEventGesture`, not a Button): no waiting for lifts, and drumming
/// with two or more fingers loses nothing when touches overlap. The button sinks while any finger is down, and
/// each tap gives a selection tick (at most one every 80 ms).
struct ReflexTapFrenzyView: View {
    let isLive: Bool
    /// Length of the tapping window in seconds.
    let duration: TimeInterval
    /// The count the host has accepted.
    let confirmed: Int
    /// My palette index: the button is mine, so it is painted in my colour.
    let myColor: Int
    let onProgress: (Int) -> Void
    /// The view gets a fresh identity each round, so this is when the window opened on this device.
    @State private var start = Date()
    @State private var batcher = TapBatcher()
    /// Set by `flushLoop` once the window has closed (the view re-renders on taps and this, not on a timer).
    @State private var closed = false
    /// Fingers currently down; resets by itself when the gesture ends or is cancelled.
    @GestureState private var touches: Set<SpatialEventCollection.Event.ID> = []

    var body: some View {
        let isOpen = isLive && !closed
        VStack(spacing: AppTheme.Spacing.m) {
            counter(isOpen: isOpen)
            // As big a circle as the space under the counter allows (capped for iPad): the whole thing is the target.
            GeometryReader { geo in
                let side = max(0, min(geo.size.width, geo.size.height, 460))
                button(isOpen: isOpen, pressed: isOpen && !touches.isEmpty, side: side)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(maxHeight: .infinity)
        .task { await flushLoop() }
    }

    /// The count on a chalk card, with the time left as a bar that drains in my colour.
    private func counter(isOpen: Bool) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xs) {
                Text("\(max(batcher.count, confirmed))")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(batcher.count)))
                    .animation(.snappy(duration: 0.12), value: batcher.count)
                Text(isOpen ? "taps" : "taps, time's up")
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.onFill.opacity(0.7))
            }
            .foregroundStyle(AppTheme.Ink.onFill)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isOpen)) { timeline in
                let left = max(0, min(1, 1 - timeline.date.timeIntervalSince(start) / max(duration, 0.1)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(KitchenPalette.stoneware.color)
                        Capsule()
                            .fill(Color(buttonPaletteIndex: myColor))
                            .frame(width: geo.size.width * (isOpen ? left : 0))
                    }
                }
                .frame(height: 8)
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.s)
        .background(KitchenPalette.chalk.color, in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                .strokeBorder(ReflexLook.tileEdge.color.opacity(0.5), lineWidth: AppTheme.Stroke.hairline)
        }
        .shadow(color: ReflexLook.contact.color.opacity(0.22), radius: 3, y: 2)
        .accessibilityElement(children: .combine)
    }

    private func button(isOpen: Bool, pressed: Bool, side: CGFloat) -> some View {
        let fill = isOpen ? Color(buttonPaletteIndex: myColor) : KitchenPalette.stoneware.color
        let edge = isOpen ? PlayerTint(buttonIndex: myColor).hex.mixed(with: KitchenPalette.contact, amount: 0.35).color
                          : ReflexLook.tileEdge.color
        let label = isOpen ? Color.readableLabel(onButtonPaletteIndex: myColor) : AppTheme.Ink.onFill.opacity(0.6)
        return ReflexTile(fill: fill, edge: edge, shape: Circle(), pressed: pressed, lift: max(6, side * 0.03)) {
            VStack(spacing: side * 0.02) {
                Image(systemName: isOpen ? "hand.tap.fill" : "hand.raised.fill")
                    .font(.system(size: side * 0.22, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(isOpen ? "Tap" : "Stop")
                    .font(.system(size: side * 0.12, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(label)
        }
        // A chalk ring round the button, like the bezel of a real push button.
        .background {
            Circle()
                .fill(KitchenPalette.chalk.color)
                .padding(-side * 0.035)
                .shadow(color: ReflexLook.contact.color.opacity(0.25), radius: 4, y: 3)
        }
        .frame(width: side * 0.9, height: side * 0.9)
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
        ReflexHaptics.select()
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
