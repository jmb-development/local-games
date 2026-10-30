#if os(iOS)
import SwiftUI
import GameCore

/// A Liquid Glass capsule announcing whose turn it is (or any phase text). When `isMyTurn` it is tinted,
/// bounces its icon and plays a light haptic each time it becomes your turn.
///
///     TurnBanner(text: myTurn ? "Your turn!" : "\(name)'s turn", isMyTurn: myTurn)
public struct TurnBanner: View {
    /// The text to show.
    public let text: String
    /// Emphasise (tint, icon bounce, haptic).
    public let isMyTurn: Bool
    /// Tint when `isMyTurn` (defaults to the app accent).
    public let tint: Color?
    /// SF Symbol shown before the text.
    public let systemImage: String

    /// Creates a banner.
    public init(text: String, isMyTurn: Bool = false, tint: Color? = nil, systemImage: String? = nil) {
        self.text = text
        self.isMyTurn = isMyTurn
        self.tint = tint
        self.systemImage = systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass")
    }

    /// The view content.
    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            Text(text)
                .lineLimit(2)
                .contentTransition(.opacity)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.white : Color.primary)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(isMyTurn ? Glass.regular.tint(tint ?? AppTheme.accent) : Glass.regular, in: .capsule)
        .animation(.snappy, value: text)
        .animation(.snappy, value: isMyTurn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A ring that empties as time runs out, with the seconds left in the middle. Turns red and pulses in the
/// last quarter. Drive `remaining` from the public view (e.g. a deadline minus now in a `TimelineView`).
///
///     CountdownRing(remaining: view.secondsLeft, total: 30)
public struct CountdownRing: View {
    /// Seconds left.
    public let remaining: TimeInterval
    /// Length of the phase.
    public let total: TimeInterval
    /// Diameter in points.
    public let size: CGFloat
    /// Ring colour while not urgent.
    public let tint: Color

    /// Creates a ring.
    public init(remaining: TimeInterval, total: TimeInterval, size: CGFloat = 56, tint: Color = AppTheme.accent) {
        self.remaining = remaining
        self.total = total
        self.size = size
        self.tint = tint
    }

    /// The view content.
    public var body: some View {
        let c = Countdown(remaining: remaining, total: total)
        let color = c.isUrgent ? Color(paletteIndex: 0) : tint
        let line = max(4, size / 9)
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: line)
            Circle()
                .trim(from: 0, to: c.fraction)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(c.displaySeconds)")
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        }
        .frame(width: size, height: size)
        .scaleEffect(c.isUrgent && c.displaySeconds % 2 == 1 ? 1.06 : 1)
        .animation(.linear(duration: 0.25), value: c.fraction)
        .animation(.snappy, value: c.displaySeconds)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(c.displaySeconds) seconds left"))
    }
}

/// A burst of falling confetti in the player palette, drawn with `Canvas`. Ignores touches, stops on its own
/// and shows nothing when Reduce Motion is on.
public struct ConfettiView: View {
    private let particles: [ConfettiParticle]
    private let lifetime: Double
    @State private var start = Date()
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates a burst of `count` pieces; the same `seed` gives the same burst.
    public init(count: Int = 120, seed: UInt64 = 7) {
        particles = ConfettiParticle.burst(count: count, seed: seed)
        lifetime = ConfettiParticle.lifetime(of: particles)
    }

    /// The view content.
    public var body: some View {
        // Plain Sendable copies, so the timeline/canvas closures never touch the view's main-actor state.
        let startDate = start
        let pieces = particles
        Group {
            if !reduceMotion && !finished {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        let t = timeline.date.timeIntervalSince(startDate)
                        for p in pieces {
                            guard let pos = p.position(at: t) else { continue }
                            var ctx = context
                            ctx.translateBy(x: pos.x * size.width, y: pos.y * size.height)
                            ctx.rotate(by: .radians(pos.angle))
                            let rect = CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.size / 2)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5),
                                     with: .color(Color(paletteIndex: p.colorIndex)))
                        }
                    }
                }
                .task {
                    try? await Task.sleep(for: .seconds(lifetime))
                    finished = true
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
