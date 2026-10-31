#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// A grid of big player tiles to pick from (night choices and day votes). Players outside `allowed` are dimmed.
struct PlayerPickGrid: View {
    let players: [PlayerInfo]
    let allowed: Set<PlayerID>
    let selected: PlayerID?
    /// Short labels under a tile, e.g. "2 votes" or "Saved last night".
    let badges: [PlayerID: String]
    let me: PlayerID
    let tint: Color
    let onPick: (PlayerID) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            ForEach(players) { player in
                let enabled = allowed.contains(player.id)
                Button {
                    onPick(player.id)
                } label: {
                    PickTile(player: player, isSelected: player.id == selected, isEnabled: enabled,
                             badge: badges[player.id] ?? (player.id == me ? "You" : nil), tint: tint)
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(Text(accessibilityText(player, enabled: enabled)))
                .accessibilityAddTraits(player.id == selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
        .animation(.snappy, value: selected)
    }

    private func accessibilityText(_ player: PlayerInfo, enabled: Bool) -> String {
        var parts = [player.id == me ? "\(player.name), you" : player.name]
        if let badge = badges[player.id] { parts.append(badge) }
        if !enabled { parts.append("not available") }
        return parts.joined(separator: ", ")
    }
}

private struct PickTile: View {
    let player: PlayerInfo
    let isSelected: Bool
    let isEnabled: Bool
    let badge: String?
    let tint: Color

    var body: some View {
        VStack(spacing: 6) {
            PlayerAvatarView(player: player, size: 56, isHighlighted: isSelected)
            Text(player.name)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(badge ?? " ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(isSelected ? tint.opacity(0.28) : Color.primary.opacity(0.07), in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isSelected ? tint : Color.primary.opacity(0.08), lineWidth: isSelected ? 3 : 1)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .scaleEffect(isSelected ? 1.04 : 1)
        .contentShape(.rect(cornerRadius: 20))
    }
}

/// "3 of 6 have chosen" as a small glass capsule with a rolling number (it sits in the top bar).
struct ProgressPill: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "person.3.fill")
            .font(.footnote.weight(.semibold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText())
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .animation(.snappy, value: text)
    }
}

/// The narrator's log, newest at the bottom.
struct AnnouncementsCard: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("What happened", systemImage: "scroll.fill")
                .font(.headline)
                .fontDesign(.rounded)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == lines.count - 1 ? Font.callout.weight(.semibold) : Font.callout)
                    .foregroundStyle(index == lines.count - 1 ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: AppTheme.cornerRadius))
        .animation(.smooth, value: lines)
    }
}

/// "They were a Werewolf" with the role's symbol, in the role's colour.
struct RoleBadge: View {
    let role: Werewolf.Role
    var prefix: String = "They were"

    var body: some View {
        let tint = Color(paletteIndex: role.paletteIndex)
        HStack(spacing: 8) {
            Image(systemName: role.symbolName)
            Text("\(prefix) \(role.withArticle)")
        }
        .font(.title3.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(Color.readableText(onPaletteIndex: role.paletteIndex))
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(tint), in: .capsule)
    }
}

/// The seer's verdict mark: a red paw print for a werewolf, a green check otherwise.
struct SeerVerdictIcon: View {
    let isWerewolf: Bool

    var body: some View {
        Image(systemName: isWerewolf ? "pawprint.circle.fill" : "checkmark.circle.fill")
            .foregroundStyle(isWerewolf ? Color.red : Color.green)
            .accessibilityLabel(Text(isWerewolf ? "Werewolf" : "Not a werewolf"))
    }
}

/// A one-line note for players watching rather than acting.
struct SpectatorNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.headline)
            .fontDesign(.rounded)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
    }
}

/// "You're dead — enjoy the show" pinned to the bottom for dead players.
struct DeadBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "xmark.circle.fill").font(.title2)
            Text("You're dead — enjoy the show")
                .font(.headline)
                .fontDesign(.rounded)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular.tint(Color.gray.opacity(0.35)), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// A `CountdownRing` driven locally from when this phase arrived.
struct PhaseClock: View {
    let start: Date
    let duration: Double
    var size: CGFloat = 46
    var tint: Color = AppTheme.accent

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                          size: size, tint: tint)
        }
    }
}

/// Deep navy sky with stars at night, a warm sunrise at dawn, the app backdrop by day.
struct WerewolfBackdrop: View {
    let phase: Werewolf.Phase

    var body: some View {
        ZStack {
            switch phase {
            case .night:
                NightSky().transition(.opacity)
            case .dawn:
                LinearGradient(colors: [Color(red: 0.98, green: 0.55, blue: 0.30).opacity(0.55),
                                        Color(red: 0.93, green: 0.44, blue: 0.69).opacity(0.35),
                                        Color(red: 0.40, green: 0.35, blue: 0.75).opacity(0.25)],
                               startPoint: .top, endPoint: .bottom)
                    .transition(.opacity)
            case .roleReveal, .discussion, .voting, .verdict, .gameOver:
                Color.clear
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: phase)
    }
}

/// The night sky: a navy gradient, a field of stars and a soft glow where the moon hangs.
struct NightSky: View {
    /// Computed once, not on every render of the backdrop.
    private static let stars = WerewolfStar.field(count: 80, seed: 11)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.02, green: 0.04, blue: 0.14),
                                    Color(red: 0.07, green: 0.08, blue: 0.26),
                                    Color(red: 0.13, green: 0.10, blue: 0.32)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 1, green: 0.95, blue: 0.75).opacity(0.22), .clear],
                           center: UnitPoint(x: 0.8, y: 0.12), startRadius: 4, endRadius: 220)
            Canvas { context, size in
                for star in Self.stars {
                    let rect = CGRect(x: CGFloat(star.x) * size.width, y: CGFloat(star.y) * size.height,
                                      width: CGFloat(star.size), height: CGFloat(star.size))
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(star.alpha)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
