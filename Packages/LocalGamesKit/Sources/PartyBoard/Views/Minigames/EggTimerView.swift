#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Blind Egg Timer: the target, a cream enamel kitchen timer whose digits cloud over after `visibleFor`
/// seconds, and a big Stop button.
struct EggTimerView: View {
    let view: EggTimer.View
    let mine: MiniPrivate?
    /// Everyone in the minigame, in seat order.
    let everyone: [PlayerID]
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var stoppedAt: Double?

    var body: some View {
        let stopped = stoppedAt ?? mine?.value
        VStack(spacing: 16) {
            DoneStrip(ids: everyone, done: Set(view.stopped), players: players, me: me)
            VStack(spacing: 2) {
                Text("Stop at exactly").textRole(.eyebrow)
                Text(String(format: "%.2f s", view.target))
                    .textRole(.hudNumeralLarge)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            TimelineView(.animation) { _ in
                let t = stopped ?? clock.elapsed()
                let hidden = stopped == nil && t > EggTimer.visibleFor
                ZStack {
                    // The timer: a butter enamel body, a cream dial and twelve ticks round it.
                    Circle()
                        .fill(PartyColors.gold)
                        .glazeFinish(Circle())
                        .overlay { Circle().strokeBorder(KitchenPalette.syrup.color.opacity(0.5), lineWidth: 1.5) }
                        .elevation(.lifted)
                    Circle()
                        .fill(KitchenPalette.ceramic.color)
                        .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.15), lineWidth: 1) }
                        .padding(18)
                    Canvas { ctx, size in
                        let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
                        let ink = DesignTokens.Ink.primary.light.color
                        for k in 0..<12 {
                            let a = Double(k) * Double.pi / 6, major = k % 3 == 0
                            let outer = r - 24, inner = outer - (major ? 10 : 6)
                            var tick = Path()
                            tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * inner, y: c.y + CGFloat(sin(a)) * inner))
                            tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * outer, y: c.y + CGFloat(sin(a)) * outer))
                            ctx.stroke(tick, with: .color(ink.opacity(major ? 0.5 : 0.22)),
                                       style: StrokeStyle(lineWidth: major ? 3 : 2, lineCap: .round))
                        }
                    }
                    .accessibilityHidden(true)
                    Text(String(format: "%.2f", t))
                        .font(.system(size: 60, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 34)
                        .foregroundStyle(DesignTokens.Ink.primary.light.color)
                        .blur(radius: hidden ? 14 : 0)
                        .opacity(hidden ? 0.2 : 1)
                    if hidden {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 40, weight: .bold))
                            .foregroundStyle(DesignTokens.Ink.secondary.light.color)
                    }
                }
                // Up to 230 pt, shrinking on short phones (375 x 667) so the Stop button stays on screen.
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 230, maxHeight: 230)
                .animation(.easeInOut(duration: 0.4), value: hidden)
            }
            if let stopped {
                Text(String(format: "You stopped at %.2f s", stopped))
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, AppTheme.Spacing.l)
                    .padding(.vertical, AppTheme.Spacing.s)
                    .hudSolid()
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                Button {
                    let at = clock.elapsed()
                    stoppedAt = at
                    send(.mark(0, t: at))
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
                .buttonStyle(.bigPrimary(tint: AppTheme.Accent.tomato))
                .padding(.horizontal, 24)
            }
        }
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .heavy), trigger: stoppedAt != nil)
    }
}
#endif
