#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Green Light: the whole card is the button. Red means wait (a tap knocks you out); green means GO.
/// Taps register on touch-down, so nobody loses time lifting their finger. The GO buzz is the host's
/// `.haptic(.heavy)` effect, played by the session.
struct ReflexGreenLightView: View {
    let isLive: Bool
    let status: Reflex.RoundStatus
    let onTap: () -> Void
    @State private var breathe = false
    /// One tap per round: a second finger would only earn a "you already answered" toast.
    @State private var sent = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let canTap = status == .waiting
        let colorIndex = isLive ? 2 : 0
        ZStack {
            RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                .fill(Color(paletteIndex: colorIndex).gradient)
            RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
                .strokeBorder(.white.opacity(0.5), lineWidth: 3)
            VStack(spacing: 18) {
                trafficLight
                Text(isLive ? "GO!" : "WAIT…")
                    .font(.system(size: 76, weight: .black))
                    .scaleEffect(isLive ? 1.1 : (breathe ? 1.0 : 0.94))
                Text(subtitle)
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 28)
            .fontDesign(.rounded)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .bottom)
        .saturation(canTap ? 1 : 0.35)
        .contentShape(.rect)
        // Collapse to one element first, so the touch-down modifier's button trait and action land on it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(isLive ? "Green light. Tap now!" : "Red light. Wait for green."))
        .modifier(ReflexTouchDown(isEnabled: canTap && !sent) {
            sent = true
            onTap()
        })
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { breathe = true }
        }
    }

    /// Three lamps; the lit one matches the screen.
    private var trafficLight: some View {
        VStack(spacing: 10) {
            lamp(index: 0, lit: !isLive)
            lamp(index: 5, lit: false)
            lamp(index: 2, lit: isLive)
        }
        .padding(12)
        .background(.black.opacity(0.55), in: .capsule)
        .accessibilityHidden(true)
    }

    private func lamp(index: Int, lit: Bool) -> some View {
        Circle()
            .fill(Color(paletteIndex: index).opacity(lit ? 1 : 0.25))
            .frame(width: 44, height: 44)
            .shadow(color: lit ? Color(paletteIndex: index) : .clear, radius: lit ? 14 : 0)
    }

    private var subtitle: String {
        switch status {
        case .answered: return "Got it! Waiting for the others"
        case .out: return "Too early — you're out this round"
        case .waiting: return isLive ? "Tap anywhere, fast!" : "Don't tap until it turns green"
        }
    }
}
#endif
