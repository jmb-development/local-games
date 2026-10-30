#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone: everyone's avatar with points (✓ / ✗ while a round is on), the round and micro-game, a countdown
/// ring, and a banner saying what is happening and what I can do now.
struct ReflexHeader: View {
    let view: Reflex.PublicView
    let status: Reflex.RoundStatus
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let tint = Color(paletteIndex: view.game.paletteIndex)
        let banner = ReflexText.banner(view, status: status)
        let roundText: String = view.phase == .finished ? "All \(view.totalRounds) rounds played"
                                                        : "Round \(view.round) of \(view.totalRounds)"
        let titleText: String = view.phase == .finished ? "🏆 Final scores" : "\(view.game.emoji) \(view.game.title)"
        VStack(spacing: 8) {
            PlayerStrip(players: playersInGame, badges: badges, me: me)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(roundText)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    Text(titleText)
                        .font(.title3.weight(.heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .fontDesign(.rounded)
                Spacer(minLength: 8)
                RoundDots(round: view.round, total: view.totalRounds, phase: view.phase, tint: tint)
                ReflexCountdown(duration: view.phaseDuration, tint: tint,
                                isRedLight: view.phase == .play && view.game == .greenLight && !view.isLive)
                    .id(view.stage)   // a fresh ring (and start time) for every phase / play stage
            }
            .padding(.horizontal, 16)
            TurnBanner(text: banner.text, isMyTurn: banner.canAct, tint: tint, systemImage: symbol)
                .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
        .animation(.snappy, value: view.round)
    }

    /// Players still in the match, in seat order.
    private var playersInGame: [PlayerInfo] {
        let ids = Set(view.scoreboard.map(\.player))
        return players.filter { ids.contains($0.id) }
    }

    private var badges: [PlayerID: String] {
        Dictionary(view.scoreboard.map { ($0.player, ReflexText.badge($0)) }, uniquingKeysWith: { first, _ in first })
    }

    private var symbol: String {
        switch view.phase {
        case .intro: return "sparkles"
        case .results: return "list.number"
        case .finished: return "trophy.fill"
        case .play:
            switch status {
            case .answered: return "checkmark.seal.fill"
            case .out: return "xmark.octagon.fill"
            case .waiting:
                if !view.isLive { return view.game == .simon ? "eye.fill" : "hand.raised.fill" }
                return "hand.tap.fill"
            }
        }
    }
}

/// Five little dots: done, current, still to come.
private struct RoundDots: View {
    let round: Int
    let total: Int
    let phase: Reflex.Phase
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...max(1, total), id: \.self) { r in
                Capsule()
                    .fill(dotColor(r))
                    .frame(width: r == round && phase != .finished ? 16 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: round)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Round \(round) of \(total)"))
    }

    /// Done and (once finished) every dot in full tint, the current one lighter, the rest grey.
    private func dotColor(_ r: Int) -> Color {
        if r < round || phase == .finished { return tint }
        if r == round { return tint.opacity(0.7) }
        return Color.secondary.opacity(0.25)
    }
}

/// A `CountdownRing` driven locally from the moment this device saw the phase start. While the light is red the
/// remaining time is secret, so a pulsing traffic light shows instead. The header gives it a new identity per
/// stage, so `start` is set when the stage first shows — the ring never flashes a stale, nearly empty frame.
struct ReflexCountdown: View {
    let duration: TimeInterval?
    let tint: Color
    let isRedLight: Bool
    @State private var start = Date()
    @State private var pulse = false

    var body: some View {
        if let duration, duration > 0 {
            TimelineView(.periodic(from: start, by: 0.1)) { timeline in
                CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                              size: 50, tint: tint)
            }
        } else {
            Text(isRedLight ? "🚦" : "⏳")
                .font(.system(size: 28))
                .frame(width: 50, height: 50)
                .glassEffect(.regular, in: .circle)
                .scaleEffect(pulse ? 1.08 : 0.95)
                .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }
                .accessibilityLabel(Text(isRedLight ? "Wait for green" : "Waiting"))
        }
    }
}

/// Button feedback for the big custom-drawn targets: a quick squash.
struct ReflexPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .brightness(configuration.isPressed ? 0.06 : 0)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Fires `action` the instant a finger touches down (not on lift), for reaction-time games.
struct ReflexTouchDown: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void
    @State private var isDown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isDown && isEnabled ? 0.97 : 1)
            .animation(.spring(response: 0.15, dampingFraction: 0.6), value: isDown)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isDown else { return }
                        isDown = true
                        if isEnabled { action() }
                    }
                    .onEnded { _ in isDown = false }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if isEnabled { action() }
            }
    }
}

/// A player for avatars and names, with a stand-in for someone who already left.
func reflexPlayer(_ id: PlayerID, in players: [PlayerInfo]) -> PlayerInfo {
    players.first { $0.id == id }
        ?? PlayerInfo(id: id, name: StandingsFormatter.departedName, avatar: "👤", colorIndex: 0)
}
#endif
