#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// A grid of place cards to pick from (night choices and day votes): each player's avatar, mark and name on a cream
/// card standing on the table. The chosen card lifts and gets a terracotta outline and a check; players you can't
/// pick sit flat on an oat well. Terracotta for every role and phase, so the colour gives nothing away.
struct PlayerPickGrid: View {
    let players: [PlayerInfo]
    let allowed: Set<PlayerID>
    let selected: PlayerID?
    /// Short labels under a card, e.g. "2 votes" or "Pack".
    let badges: [PlayerID: String]
    let me: PlayerID
    let onPick: (PlayerID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: AppTheme.Spacing.s)], spacing: AppTheme.Spacing.s) {
            ForEach(players) { player in
                let enabled = allowed.contains(player.id)
                Button {
                    onPick(player.id)
                } label: {
                    PlaceCard(player: player, isSelected: player.id == selected, isEnabled: enabled,
                              badge: badges[player.id] ?? (player.id == me ? "You" : nil))
                }
                .buttonStyle(.pressable)
                .disabled(!enabled)
                .accessibilityLabel(Text(accessibilityText(player, enabled: enabled)))
                .accessibilityAddTraits(player.id == selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            }
        }
        // Room for the lifted card's outline and shadow.
        .padding(.vertical, AppTheme.Spacing.xxs)
        .sensoryFeedback(.selection, trigger: selected)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: selected)
    }

    private func accessibilityText(_ player: PlayerInfo, enabled: Bool) -> String {
        var parts = [player.id == me ? "\(player.name), you" : player.name]
        if let badge = badges[player.id] { parts.append(badge) }
        if !enabled { parts.append("not available") }
        return parts.joined(separator: ", ")
    }
}

private struct PlaceCard: View {
    let player: PlayerInfo
    let isSelected: Bool
    let isEnabled: Bool
    let badge: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
        VStack(spacing: AppTheme.Spacing.xs) {
            PlayerAvatarView(player: player, size: 52)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 52)
            Text(player.name)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(badge ?? " ")
                .textRole(.badge)
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, AppTheme.Spacing.s)
        .padding(.horizontal, AppTheme.Spacing.xxs + 2)
        .frame(maxWidth: .infinity, minHeight: 124)
        .background(fill, in: shape)
        .glazeFinish(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .selectionOutline(isSelected ? AppTheme.Accent.terracotta : nil, radius: AppTheme.Radius.tile)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.Label.onTerracotta)
                    .frame(width: 24, height: 24)
                    .background(AppTheme.Accent.terracotta, in: .circle)
                    .offset(x: 6, y: -6)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .elevation(isSelected ? .lifted : .contact)
        .offset(y: isSelected ? -3 : 0)
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(shape)
    }

    private var fill: Color {
        guard isEnabled else { return AppTheme.Surface.oat }
        return isSelected ? AppTheme.Surface.raised : AppTheme.Surface.card
    }
}

/// "Waiting for the others": a pulsing hourglass, how many have acted and the counters. The same on every phone.
struct WaitingRow: View {
    let title: String
    let progress: String?
    let done: Int
    let total: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "hourglass")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                if let progress {
                    Text(progress)
                        .textRole(.chip)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: AppTheme.Spacing.xs)
            if total > 0 { ProgressPips(done: done, total: total) }
        }
        .frame(minHeight: 44)
        .animation(AppTheme.Motion.state, value: progress)
        .accessibilityElement(children: .combine)
    }
}

/// The narrator's log, newest at the bottom.
struct AnnouncementsCard: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Label("What happened", systemImage: "text.book.closed.fill")
                .textRole(.eyebrow)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let latest = index == lines.count - 1
                Text(line)
                    .font(latest ? Font.subheadline.weight(.semibold) : Font.subheadline)
                    .foregroundStyle(latest ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tableCard(alignment: .leading)
        .animation(AppTheme.Motion.screen, value: lines)
    }
}

/// "They were a Werewolf": the role's symbol and name on an oat chip. Neutral ink, never a role colour.
struct RoleBadge: View {
    let role: Werewolf.Role
    var prefix: String = "They were"

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: role.symbolName)
            Text("\(prefix) \(role.withArticle)")
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .background(AppTheme.Surface.oat, in: .capsule)
        .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .accessibilityElement(children: .combine)
    }
}

/// The seer's verdict mark: a paw print for a werewolf, a check otherwise. Shape, not colour, carries it, so a
/// red or green flash can't be read from across the table.
struct SeerVerdictIcon: View {
    let isWerewolf: Bool

    var body: some View {
        Image(systemName: isWerewolf ? "pawprint.circle.fill" : "checkmark.circle.fill")
            .foregroundStyle(AppTheme.Ink.primary)
            .accessibilityLabel(Text(isWerewolf ? "Werewolf" : "Not a werewolf"))
    }
}

/// A calm note for players watching rather than acting, on a cream card.
struct SpectatorNote: View {
    let text: String
    var systemImage: String = "eye.fill"

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            SaucerTile(systemImage: systemImage, tint: AppTheme.Ink.secondary, size: 40)
            Text(text)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tableCard()
        .accessibilityElement(children: .combine)
    }
}

/// "Your notes": the same card for every role at night and in the role sheet (see `Werewolf.notes`).
struct NotesCard: View {
    let context: GameViewContext<Werewolf>

    var body: some View {
        let lines = Werewolf.notes(view: context.publicView, me: context.privateView, myID: context.me) { context.name($0) }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Label("Your notes", systemImage: "note.text")
                    .textRole(.eyebrow)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tableCard(padding: AppTheme.Spacing.s + 2, alignment: .leading)
            .animation(AppTheme.Motion.state, value: lines)
        }
    }
}
#endif
