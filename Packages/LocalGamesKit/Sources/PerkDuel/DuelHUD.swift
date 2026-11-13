#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The HUD groups that are not thumb controls (spec 3.4): the score capsule top-centre and the two toggles
// top-trailing. Health, ammo and the roll wait are drawn on the figures in the world by the arena, not here.
// Every piece is on the solid warm surface: the kitchen behind is light, and glass over a light scene washes out.

/// Top-centre: one solid capsule, at most 240 x 36 pt (spec 3.5), with every player's avatar (with their shape
/// mark, so colour is never the only cue) and a pip per round win toward the target. Two players sit side by
/// side with their pips beside them; three or four put the pips under each avatar so four fit in 240 pt. From 5 s
/// before the kettle the round clock joins in an inset at the trailing end.
///
/// Widths come from `DuelScoreMetrics` (tested): two players at 5 wins with the clock are 238 pt, four at 4 wins
/// 224 pt. The clock inset has a fixed width that holds two monospaced digits, so it is never squeezed.
///
/// Equatable on what it shows, so a snapshot that only moved figures and peas (30 a second) skips it.
struct DuelScoreBar: View, Equatable {
    struct Entry: Equatable, Identifiable {
        var id: PlayerID
        var player: PlayerInfo?
        var wins: Int
        var alive: Bool
    }

    let entries: [Entry]
    let winsToTake: Int
    let me: PlayerID
    /// Whole seconds shown in the clock inset (nil: no clock).
    let clock: DuelRoundClock?

    init(view: PerkDuel.PublicView, me: PlayerID, players: [PlayerInfo]) {
        entries = view.fighters.map { f in
            Entry(id: f.id, player: players.first { $0.id == f.id }, wins: f.wins, alive: f.alive || view.phase != .combat)
        }
        winsToTake = view.winsToTake
        self.me = me
        clock = DuelRoundClock(view)
    }

    /// Pip size and gap: a little smaller in the compact layout and for long targets.
    private var compact: Bool { DuelScoreMetrics.compact(players: entries.count) }
    private var pipSize: CGFloat { CGFloat(DuelScoreMetrics.pipSize(players: entries.count, winsToTake: winsToTake)) }
    private var pipSpacing: CGFloat { CGFloat(DuelScoreMetrics.pipSpacing(players: entries.count)) }

    var body: some View {
        HStack(spacing: CGFloat(DuelScoreMetrics.gap)) {
            ForEach(entries) { entry in
                chip(entry)
            }
            if let clock {
                clockInset(clock)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, CGFloat(DuelScoreMetrics.end))
        .frame(height: 36)
        .frame(maxWidth: CGFloat(DuelScoreMetrics.maxWidth))
        .hudSolid()
        .animation(AppTheme.Motion.state, value: entries.map(\.wins))
        .animation(AppTheme.Motion.state, value: clock == nil)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func chip(_ entry: Entry) -> some View {
        let isMe = entry.id == me
        let mark = entry.player.map { DuelPalette.playerMarkColor(index: $0.colorIndex) } ?? AppTheme.Ink.secondary
        let avatar = Group {
            if let player = entry.player {
                PlayerAvatarView(player: player, size: 24)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 24)
            } else {
                Circle().fill(AppTheme.Surface.oat).frame(width: 24, height: 24)
            }
        }
        .opacity(entry.alive ? 1 : 0.45)
        .overlay {
            if isMe { Circle().strokeBorder(mark, lineWidth: 2).padding(-2) }
        }
        let pips = WinPips(wins: entry.wins, target: winsToTake, color: mark, size: pipSize, spacing: pipSpacing)
        Group {
            if compact {
                VStack(spacing: 2) {
                    avatar
                    pips
                }
            } else {
                HStack(spacing: CGFloat(DuelScoreMetrics.chipGap)) {
                    avatar
                    pips
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(isMe ? "You" : (entry.player?.name ?? "Player")): \(entry.wins) of \(winsToTake) round wins"))
    }

    /// A fixed-width inset (`DuelScoreMetrics.clockWidth`): the symbol and a box exactly two monospaced 15 pt
    /// digits wide. A fixed point size, not a text style, so a large Dynamic Type setting cannot push the capsule
    /// past 240 pt and cut the count to "...". The count is at most 25 (the kettle) or 20 (the cap).
    private func clockInset(_ clock: DuelRoundClock) -> some View {
        HStack(spacing: 2) {
            Image(systemName: clock.boiling ? "flame.fill" : "timer")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(clock.boiling ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
                .frame(width: CGFloat(DuelScoreMetrics.clockSymbol))
            Text(verbatim: "\(min(clock.seconds, 99))")
                .font(.system(size: 15, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText(countsDown: true))
                .lineLimit(1)
                .fixedSize()
                .frame(width: CGFloat(DuelScoreMetrics.clockDigitsWidth))
        }
        .padding(.horizontal, CGFloat(DuelScoreMetrics.clockPadding))
        .frame(width: CGFloat(DuelScoreMetrics.clockWidth), height: 26)
        .background(AppTheme.Surface.oat, in: .capsule)
        .layoutPriority(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(clock.boiling ? "\(clock.seconds) seconds left in the round"
                                               : "The kettle boils in \(clock.seconds) seconds"))
    }
}

/// What the score capsule's clock inset shows: from 5 s before the kettle, the seconds until it boils; after it,
/// the seconds until the round's hard cap.
struct DuelRoundClock: Equatable {
    var seconds: Int
    var boiling: Bool

    /// Nil outside combat and until the kettle is 5 s away.
    init?(_ view: PerkDuel.PublicView) {
        guard view.phase == .combat else { return nil }
        let t = view.roundTime, kettle = PerkDuel.Tuning.kettleStart
        guard t >= kettle - 5 else { return nil }
        boiling = t >= kettle
        let end = boiling ? PerkDuel.Tuning.roundCap : kettle
        seconds = max(0, Int((end - t).rounded(.up)))
    }
}

/// Dots toward the win target: a filled dot per win in the player's mark colour, a hollow ink ring per win still
/// needed (readable on light and dark surfaces, and not by colour alone).
struct WinPips: View {
    let wins: Int
    let target: Int
    let color: Color
    var size: CGFloat = 7
    var spacing: CGFloat = 3

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<max(target, 1), id: \.self) { i in
                Circle()
                    .fill(i < wins ? color : Color.clear)
                    .overlay {
                        if i >= wins { Circle().strokeBorder(AppTheme.Ink.secondary, lineWidth: 1.25) }
                    }
                    .frame(width: size, height: size)
            }
        }
        .animation(AppTheme.Motion.setDown, value: wins)
    }
}

/// Top-trailing: the two switches, each a 32 pt solid circle in a 44 pt target (spec 3.4). Auto-flick flicks at a
/// rival in reach while the aim thumb is up; Jump button swaps the stick's up gesture for a Jump button.
struct DuelToggles: View {
    @Binding var autoFlick: Bool
    @Binding var jumpButton: Bool

    var body: some View {
        HStack(spacing: 0) {
            toggle(isOn: $autoFlick, on: "scope", off: "hand.tap", label: "Auto-flick",
                   hint: "Flick at a rival in reach whenever your aim thumb is up")
            toggle(isOn: $jumpButton, on: "arrow.up.circle.fill", off: "arrow.up.circle", label: "Jump button",
                   hint: "Jump with a button instead of pushing the move stick up")
        }
    }

    private func toggle(isOn: Binding<Bool>, on: String, off: String, label: String, hint: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Image(systemName: isOn.wrappedValue ? on : off)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? AppTheme.Label.onSage : AppTheme.Ink.primary)
                .contentTransition(.symbolEffect(.replace.downUp))
                .frame(width: 32, height: 32)
                .hudSolid(in: Circle(), tint: isOn.wrappedValue ? AppTheme.Accent.sage : nil)
                .frame(width: AppTheme.HUD.hitTarget, height: AppTheme.HUD.hitTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(isOn.wrappedValue ? "On" : "Off"))
        .accessibilityHint(Text(hint))
    }
}

/// A short line under the score capsule for a moment (the kettle starting, being knocked out), in its own 24 pt
/// slot (`DuelControlsLayout.notice`), so it never covers the capsule. Never kept on screen: below the 52 pt top
/// band it could sit over a figure.
struct DuelNotice: View {
    let text: String
    let symbol: String
    var urgent = false

    var body: some View {
        Label {
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(urgent ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(height: CGFloat(DuelControlsLayout.noticeSize.y))
        .hudSolid()
        .accessibilityElement(children: .combine)
    }
}
#endif
