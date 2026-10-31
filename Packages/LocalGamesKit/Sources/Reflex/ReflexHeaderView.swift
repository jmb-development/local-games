#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone: everyone's avatar with points (a checkmark or xmark while a round is on), the round and micro-game,
/// a countdown ring, and a banner saying what is happening and what I can do now. During the intro the big card
/// names the game, so the header just says "Next up".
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
        let titleText: String = view.phase == .finished ? "Final scores"
            : view.phase == .intro ? "Next up" : view.game.title
        let titleSymbol: String = view.phase == .finished ? "trophy.fill"
            : view.phase == .intro ? "forward.fill" : view.game.symbol
        VStack(spacing: 8) {
            ReflexPlayerStrip(players: playersInGame, scoreboard: view.scoreboard, me: me)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(roundText)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    Label(titleText, systemImage: titleSymbol)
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

/// Everyone still playing: avatar, name and points, with a checkmark (answered) or xmark (out) symbol while a
/// round is on. Centered when everyone fits; scrolls sideways when the table is crowded.
private struct ReflexPlayerStrip: View {
    let players: [PlayerInfo]
    let scoreboard: [Reflex.ScoreLine]
    let me: PlayerID

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row.frame(maxWidth: .infinity)
            ScrollView(.horizontal) { row }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(players) { player in
                item(player, badge: scoreboard.first { $0.player == player.id }.map(ReflexText.badge))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func item(_ player: PlayerInfo, badge: (text: String, symbol: String?, spoken: String)?) -> some View {
        let isMe = player.id == me
        return VStack(spacing: 4) {
            PlayerAvatarView(player: player, size: 48)
                .overlay(alignment: .bottom) {
                    if isMe {
                        Text("YOU")
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.readableText(onPaletteIndex: player.colorIndex))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(player: player), in: .capsule)
                            .offset(y: 6)
                    }
                }
            Text(player.name)
                .font(.caption.weight(.medium))
                .fontDesign(.rounded)
                .lineLimit(1)
                .frame(maxWidth: 76)
                .padding(.top, isMe ? 4 : 0)
            if let badge {
                Group {
                    if let symbol = badge.symbol {
                        Label(badge.text, systemImage: symbol)
                            .labelStyle(.titleAndIcon)
                    } else {
                        Text(badge.text)
                    }
                }
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color(player: player).opacity(0.2), in: .capsule)
                .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(([isMe ? "\(player.name), you" : player.name]
                                  + (player.isBot ? ["computer player"] : [])
                                  + (badge.map { [$0.spoken] } ?? [])).joined(separator: ", ")))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let duration, duration > 0 {
            TimelineView(.periodic(from: start, by: 0.1)) { timeline in
                CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                              size: 50, tint: tint)
            }
        } else {
            Image(systemName: isRedLight ? "light.beacon.max.fill" : "hourglass")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isRedLight ? Color.red : Color.secondary)
                .frame(width: 50, height: 50)
                .glassEffect(.regular, in: .circle)
                .scaleEffect(reduceMotion ? 1 : (pulse ? 1.08 : 0.95))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: pulse)
                .onAppear { if !reduceMotion { pulse = true } }
                .accessibilityLabel(Text(isRedLight ? "Wait for green" : "Waiting"))
        }
    }
}

/// Fires `action` the instant a finger touches down (not on lift), for every Reflex answer target: lifting a
/// finger costs a reaction game 60–120 ms, and a Button that waits for it feels like it wants a hold.
/// One action per touch; each new touch fires again (callers guard against double answers themselves).
struct ReflexTouchDown: ViewModifier {
    let isEnabled: Bool
    /// How far the target squashes while pressed.
    var pressedScale: CGFloat = 0.97
    let action: () -> Void
    /// A `@GestureState` resets on its own when the touch ends *or is cancelled* (a system swipe, an alert), so
    /// a cancelled touch can never leave the target stuck pressed and deaf to the next one.
    @GestureState private var isDown = false

    func body(content: Content) -> some View {
        let pressed = isDown && isEnabled
        content
            .scaleEffect(pressed ? pressedScale : 1)
            .brightness(pressed ? 0.06 : 0)
            .animation(.spring(response: 0.15, dampingFraction: 0.6), value: pressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, isDown, _ in
                        // The first change of each touch is its touch-down.
                        guard !isDown else { return }
                        isDown = true
                        if isEnabled { action() }
                    }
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
        ?? PlayerInfo(id: id, name: StandingsFormatter.departedName, avatar: PlayerAvatar.fallback, colorIndex: 0)
}
#endif
