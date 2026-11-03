#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// The top zone: everyone's round wins (avatar + pips toward the target), my health, the auto-flick switch and a
/// banner saying what's happening.
struct DuelHUD: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    @Binding var autoFlick: Bool
    @ScaledMetric(relativeTo: .headline) private var bannerHeight: CGFloat = 52

    var body: some View {
        VStack(spacing: 6) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(view.fighters) { f in
                                ScoreChip(fighter: f, player: players.first(where: { $0.id == f.id }),
                                          winsToTake: view.winsToTake, isMe: f.id == me)
                            }
                        }
                    }
                    .scrollClipDisabled()
                    AutoFlickToggle(autoFlick: $autoFlick)
                }
            }
            HStack(spacing: 8) {
                let text = PerkDuel.statusText(view, me: me, names: name)
                TurnBanner(text: text, isMyTurn: isMyMoment, tint: myTint, systemImage: symbol)
                    .frame(maxWidth: .infinity)
                    .frame(height: bannerHeight)
                    .animation(.snappy, value: text)
                if let mine = view.fighter(me), mine.alive, view.phase == .combat || view.phase == .countdown {
                    HealthChip(hp: mine.hp, maxHP: mine.maxHP, shields: mine.shields)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .animation(.snappy, value: view.phase)
    }

    private func name(_ id: PlayerID) -> String { players.first(where: { $0.id == id })?.name ?? "Someone" }

    private var myTint: Color {
        Color(buttonPaletteIndex: players.first(where: { $0.id == me })?.colorIndex ?? 1)
    }

    private var isMyMoment: Bool {
        switch view.phase {
        case .combat: return view.fighter(me)?.alive ?? false
        case .picking: return view.fighter(me)?.isChoosing ?? false
        case .roundOver: return view.roundWinner == me
        case .matchOver, .finished: return view.matchWinner == me
        case .countdown: return false
        }
    }

    private var symbol: String {
        switch view.phase {
        case .countdown: return "timer"
        case .combat: return view.zone != nil ? "exclamationmark.triangle.fill" : "circle.hexagongrid.fill"
        case .roundOver: return "flag.fill"
        case .picking: return "sparkles"
        case .matchOver, .finished: return "trophy.fill"
        }
    }
}

/// The auto-flick switch: flick at the nearest rival in sight while moving with one thumb.
struct AutoFlickToggle: View {
    @Binding var autoFlick: Bool

    var body: some View {
        Button {
            autoFlick.toggle()
        } label: {
            Image(systemName: autoFlick ? "scope" : "hand.tap.fill")
                .frame(width: 24, height: 24)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.glass)
        .accessibilityLabel(Text("Auto-flick"))
        .accessibilityValue(Text(autoFlick ? "On" : "Off"))
        .accessibilityHint(Text("Flick at the nearest rival you can see while you move with one thumb"))
    }
}

/// Landscape: everyone's round wins as a compact column on the left rail, under the app's Leave capsule.
struct DuelScoreRail: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(view.fighters) { f in
                ScoreChip(fighter: f, player: players.first(where: { $0.id == f.id }),
                          winsToTake: view.winsToTake, isMe: f.id == me)
            }
        }
        .animation(.snappy, value: view.fighters.map(\.wins))
    }
}

/// Landscape: what's happening, as a small glass card at the top of the right rail (no full-width banner).
struct DuelStatusChip: View {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        let text = PerkDuel.statusText(view, me: me) { id in players.first(where: { $0.id == id })?.name ?? "Someone" }
        let urgent = view.phase == .combat && (view.zone != nil || view.fighter(me)?.alive == false)
        Label {
            Text(text)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: urgent ? "exclamationmark.triangle.fill" : "circle.hexagongrid.fill")
                .foregroundStyle(urgent ? Color.orange : Color.secondary)
        }
        .font(.footnote.weight(.bold))
        .fontDesign(.rounded)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .contentTransition(.opacity)
        .animation(.snappy, value: text)
        .accessibilityElement(children: .combine)
    }
}

/// A player's avatar with a pip per round win needed (filled = won).
struct ScoreChip: View {
    let fighter: PerkDuel.FighterView
    let player: PlayerInfo?
    let winsToTake: Int
    let isMe: Bool

    var body: some View {
        HStack(spacing: 5) {
            if let player {
                PlayerAvatarView(player: player, size: 26)
                    .opacity(fighter.alive ? 1 : 0.45)
            }
            WinPips(wins: fighter.wins, target: winsToTake,
                    color: player.map { Color(player: $0) } ?? .gray)
        }
        .padding(.leading, 4)
        .padding(.trailing, 9)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .overlay {
            if isMe { Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(isMe ? "You" : (player?.name ?? "Player")): \(fighter.wins) of \(winsToTake) round wins"))
    }
}

/// Dots toward the win target.
struct WinPips: View {
    let wins: Int
    let target: Int
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(target, 1), id: \.self) { i in
                Circle()
                    .fill(i < wins ? color : Color.secondary.opacity(0.25))
                    .frame(width: size, height: size)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: wins)
    }
}

/// My health (and soap bubbles) as a compact chip.
struct HealthChip: View {
    let hp: Int
    let maxHP: Int
    let shields: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill")
                .foregroundStyle(.red)
            Text("\(hp)")
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(hp)))
            if shields > 0 {
                Image(systemName: "bubbles.and.sparkles.fill")
                    .foregroundStyle(DuelColors.bubble)
            }
        }
        .font(.headline.weight(.heavy))
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: hp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Health \(hp) of \(maxHP)"))
    }
}
#endif
