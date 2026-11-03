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
    /// Emphasize (tint, icon bounce, haptic).
    public let isMyTurn: Bool
    /// Tint when `isMyTurn` (defaults to the app accent).
    public let tint: Color?
    /// SF Symbol shown before the text.
    public let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates a banner.
    public init(text: String, isMyTurn: Bool = false, tint: Color? = nil, systemImage: String? = nil) {
        self.text = text
        self.isMyTurn = isMyTurn
        self.tint = tint
        self.systemImage = systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass")
    }

    /// The view content.
    public var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            // Wraps (up to three lines at accessibility sizes) rather than cutting a sentence off.
            SwapText(text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(.readableLabel(on: isMyTurn ? fill : nil))
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.s)
        // Tinted glass only when it is about me; a solid fill under Reduce Transparency.
        .hudGlass(tint: isMyTurn ? fill : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var fill: Color { tint ?? AppTheme.accent }
}

/// Text that swaps cleanly when its string changes: the old string fades out, then the new one fades in, so two
/// strings are never drawn on top of each other, even when the text changes several times in quick succession
/// (fast computer turns). Use it for any status line that changes during play.
///
///     SwapText(view.isMyTurn ? "Your turn!" : "Waiting for \(name)…")
public struct SwapText: View {
    /// The string to show.
    public let text: String
    /// The string on screen; trails `text` while a swap is fading.
    @State private var shown: String?
    @State private var visible = true
    /// Bumped on every change, so only the latest swap fades the new string back in.
    @State private var generation = 0

    /// Creates the view.
    public init(_ text: String) { self.text = text }

    /// The view content.
    public var body: some View {
        Text(shown ?? text)
            .contentTransition(.identity) // never cross-fade the strings themselves
            .opacity(visible ? 1 : 0)
            .accessibilityLabel(Text(text))
            .onChange(of: text) { old, new in
                if shown == nil { shown = old } // keep the old string up while it fades
                generation += 1
                let mine = generation
                withAnimation(.easeOut(duration: 0.12)) {
                    visible = false
                } completion: {
                    guard mine == generation else { return }
                    withTransaction(Transaction(animation: nil)) { shown = new }
                    withAnimation(.snappy(duration: 0.2)) { visible = true }
                }
            }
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
    /// Ring color while not urgent.
    public let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        let color = c.isUrgent ? AppTheme.Accent.tomato : tint
        let line = max(4, size / 9)
        ZStack {
            Circle().stroke(AppTheme.Surface.oat, lineWidth: line)
            Circle()
                .trim(from: 0, to: c.fraction)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(c.displaySeconds)")
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(c.isUrgent ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                .contentTransition(.numericText(countsDown: true))
        }
        .frame(width: size, height: size)
        .scaleEffect(!reduceMotion && c.isUrgent && c.displaySeconds % 2 == 1 ? 1.06 : 1)
        .animation(.linear(duration: 0.25), value: c.fraction)
        .animation(.snappy, value: c.displaySeconds)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(c.displaySeconds) seconds left"))
    }
}

/// A burst of falling paper-cut confetti (circles and rectangles), drawn with `Canvas`: the player palette by
/// default, or just `colors` (the results screen uses the winner's colour, butter and cream). Ignores touches,
/// stops on its own and shows nothing when Reduce Motion is on.
public struct ConfettiView: View {
    private let particles: [ConfettiParticle]
    private let lifetime: Double
    private let colors: [Color]?
    @State private var start = Date()
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates a burst of `count` pieces; the same `seed` gives the same burst.
    public init(count: Int = 120, seed: UInt64 = 7) {
        particles = ConfettiParticle.burst(count: count, seed: seed)
        lifetime = ConfettiParticle.lifetime(of: particles)
        colors = nil
    }

    /// A burst of `count` larger paper pieces in `colors` (cycled); the same `seed` gives the same burst.
    public init(count: Int, seed: UInt64, colors: [Color]) {
        particles = ConfettiParticle.burst(count: count, seed: seed)
        lifetime = ConfettiParticle.lifetime(of: particles)
        self.colors = colors.isEmpty ? nil : colors
    }

    /// The view content.
    public var body: some View {
        // Plain Sendable copies, so the timeline/canvas closures never touch the view's main-actor state.
        let startDate = start
        let pieces = particles
        let palette = colors
        Group {
            if !reduceMotion && !finished {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        let t = timeline.date.timeIntervalSince(startDate)
                        for (k, p) in pieces.enumerated() {
                            guard let pos = p.position(at: t) else { continue }
                            var ctx = context
                            ctx.translateBy(x: pos.x * size.width, y: pos.y * size.height)
                            ctx.rotate(by: .radians(pos.angle))
                            let color: Color
                            let path: Path
                            if let palette {
                                // Bigger paper cuts; every third one a disc.
                                color = palette[k % palette.count]
                                let d = p.size * 1.6
                                path = k % 3 == 0
                                    ? Path(ellipseIn: CGRect(x: -d / 2, y: -d / 2, width: d, height: d))
                                    : Path(roundedRect: CGRect(x: -d / 2, y: -d / 3, width: d, height: d * 2 / 3), cornerRadius: 1.5)
                            } else {
                                color = Color(paletteIndex: p.colorIndex)
                                path = Path(roundedRect: CGRect(x: -p.size / 2, y: -p.size / 4, width: p.size, height: p.size / 2),
                                            cornerRadius: 1.5)
                            }
                            ctx.fill(path, with: .color(color))
                            ctx.stroke(path, with: .color(DesignTokens.shadowWarm.color.opacity(0.18)), lineWidth: 0.5)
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
