#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Green Light: the whole board is the button. "Wait" is a tomato octagon with a raised hand and the top lamp lit;
/// "Go" is a round green signal with a tapping hand, the bottom lamp lit and a chalk ring that bursts outward. So
/// the change is shape, word, symbol, lamp position and colour at once, plus the host's heavy GO haptic, and it
/// happens in the same frame the round goes live (no animation on the switch).
///
/// Taps register on touch-down with a light haptic. Once I've tapped, the signal shows my own time at once (or,
/// after a false start, how long before green I tapped); the place follows from the host.
struct ReflexGreenLightView: View {
    let isLive: Bool
    let status: Reflex.RoundStatus
    /// My reaction time as this phone measured it.
    let reaction: TimeInterval?
    /// After a false start: how long before green I tapped (known once green arrives here).
    let earlyBy: TimeInterval?
    let onTap: () -> Void
    /// One tap per round: a second finger would only earn a "you already answered" toast.
    @State private var sent = false
    @State private var tappedEarly = false

    var body: some View {
        let canTap = status == .waiting && !sent
        GeometryReader { geo in
            let side = max(0, min(geo.size.width - AppTheme.Spacing.l * 2, geo.size.height - 170, 420))
            VStack(spacing: AppTheme.Spacing.l) {
                lamps
                Spacer(minLength: 0)
                signal(side: side)
                Spacer(minLength: 0)
                ReflexTag(text: caption, systemImage: captionSymbol)
                    .padding(.horizontal, AppTheme.Spacing.m)
            }
            .padding(.vertical, AppTheme.Spacing.m)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .contentShape(.rect)
        // Collapse to one element first, so the touch-down modifier's button trait and action land on it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .modifier(ReflexTouchDown(isEnabled: canTap) {
            sent = true
            tappedEarly = !isLive
            onTap()
        })
    }

    // MARK: - Pieces

    /// A traffic light lying across the top of the board: red on the left, green on the right.
    private var lamps: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            lamp(ReflexLook.wait, lit: !isLive)
            lamp(ReflexLook.go, lit: isLive)
        }
        .padding(AppTheme.Spacing.xs)
        .background(KitchenPalette.rubber.color, in: .capsule)
        .overlay { Capsule().strokeBorder(KitchenPalette.chalk.color.opacity(0.18), lineWidth: 1) }
        .shadow(color: ReflexLook.contact.color.opacity(0.3), radius: 3, y: 2)
        .accessibilityHidden(true)
    }

    private func lamp(_ colour: HexColor, lit: Bool) -> some View {
        Circle()
            .fill(lit ? colour.mixed(with: KitchenPalette.chalk, amount: 0.12).color : ReflexLook.lampOff.color)
            .overlay {
                // A lit lamp's lens catches the light.
                Circle()
                    .fill(RadialGradient(colors: [KitchenPalette.chalk.color.opacity(lit ? 0.55 : 0.08), .clear],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: 16))
            }
            .frame(width: 36, height: 36)
    }

    @ViewBuilder
    private func signal(side: CGFloat) -> some View {
        ZStack {
            if isLive && !isOut {
                plate(Circle(), fill: ReflexLook.go, rim: ReflexLook.goRim, side: side)
                GoBurst(side: side)
            } else {
                plate(OctagonShape(), fill: ReflexLook.wait, rim: ReflexLook.waitRim, side: side)
            }
            VStack(spacing: side * 0.03) {
                Image(systemName: plateSymbol)
                    .font(.system(size: side * 0.24, weight: .bold))
                    .contentTransition(.identity)
                Text(plateWord)
                    .font(.system(size: side * (plateWord.count > 6 ? 0.11 : 0.17), weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, side * 0.12)
                if let plateDetail {
                    Text(plateDetail)
                        .font(.system(size: side * 0.07, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, side * 0.15)
                }
            }
            .foregroundStyle(KitchenPalette.chalk.color)
            .shadow(color: ReflexLook.contact.color.opacity(0.35), radius: 1, y: 1)
        }
        .frame(width: side, height: side)
        // The plate sinks the instant I touch it and stays down once I've tapped.
        .scaleEffect(sent ? 0.96 : 1)
        .offset(y: sent ? 3 : 0)
        .animation(nil, value: isLive)
        .animation(sent ? nil : AppTheme.Motion.setDown, value: sent)
    }

    /// An enamel signal plate: a darker fired rim, the glazed face, a chalk border ring, and a warm shadow.
    private func plate<S: InsettableShape>(_ shape: S, fill: HexColor, rim: HexColor, side: CGFloat) -> some View {
        ZStack {
            shape.fill(rim.color)
                .offset(y: sent ? 2 : 6)
                .shadow(color: ReflexLook.contact.color.opacity(0.3), radius: sent ? 3 : 8, y: sent ? 2 : 6)
            shape.fill(fill.color)
                .modifier(GlazeFinish(shape: shape))
            shape.inset(by: side * 0.05)
                .strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: max(3, side * 0.018))
        }
        .frame(width: side, height: side)
    }

    // MARK: - Words

    /// Out this round: the host said so, or I tapped on red here and the verdict is still on its way. The host's
    /// verdict wins when it arrives.
    private var isOut: Bool {
        switch status {
        case .out: return true
        case .answered: return false
        case .waiting: return tappedEarly
        }
    }

    private var plateSymbol: String {
        if isOut { return "xmark" }
        if case .answered = status { return "checkmark" }
        if sent { return "checkmark" }
        return isLive ? "hand.tap.fill" : "hand.raised.fill"
    }

    private var plateWord: String {
        if isOut { return "Too early" }
        if let reaction, sent { return Reflex.timeText(reaction) }
        return isLive ? "Go" : "Wait"
    }

    private var plateDetail: String? {
        if isOut {
            return earlyBy.map { "by \(Reflex.timeText($0))" }
        }
        if case let .answered(place) = status { return StandingsFormatter.ordinal(place) }
        return nil
    }

    private var caption: String {
        switch status {
        case .answered: return "Waiting for the others"
        case .out: return "You're out this round"
        case .waiting:
            if isOut { return "You're out this round" }
            if sent { return "Got it" }
            return isLive ? "Tap anywhere" : "Tap when it turns green"
        }
    }

    private var captionSymbol: String {
        switch status {
        case .answered: return "hourglass"
        case .out: return "xmark.circle.fill"
        case .waiting:
            if isOut { return "xmark.circle.fill" }
            return isLive ? "hand.tap.fill" : "hand.raised.fill"
        }
    }

    private var accessibilityText: String {
        if isOut { return "Too early. You're out this round." }
        if case let .answered(place) = status { return "You were \(StandingsFormatter.ordinal(place))." }
        return isLive ? "Green light. Tap now." : "Red light. Wait for green."
    }
}

/// The GO moment: a chalk ring bursts out from the signal and fades (decoration only; the signal itself is
/// already green in the first frame). Off under Reduce Motion.
private struct GoBurst: View {
    let side: CGFloat
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .strokeBorder(KitchenPalette.chalk.color, lineWidth: 6)
            .frame(width: side, height: side)
            .scaleEffect(expanded ? 1.45 : 1)
            .opacity(expanded || reduceMotion ? 0 : 0.85)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.5)) { expanded = true }
            }
    }
}
#endif
