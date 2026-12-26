#if os(iOS)
import SwiftUI
import GameCore

/// A player's character (`AvatarPortrait` of `displayLook`) on a disc of their palette color. `isHighlighted` adds
/// the current-turn ring: butter with a soft butter glow (the one coloured glow the design allows) that breathes
/// slowly, still under Reduce Motion. Computer players get a small "cpu" badge bottom-leading, so they read as bots
/// everywhere avatars appear and the bottom-trailing corner stays free for `.playerMark(colorIndex:avatarSize:)`.
public struct PlayerAvatarView: View {
    /// Who to draw.
    public let player: PlayerInfo
    /// Diameter in points.
    public let size: CGFloat
    /// Draw the glowing "current player" ring.
    public let isHighlighted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    /// Creates an avatar.
    public init(player: PlayerInfo, size: CGFloat = 44, isHighlighted: Bool = false) {
        self.player = player
        self.size = size
        self.isHighlighted = isHighlighted
    }

    /// The view content.
    public var body: some View {
        let ring = AppTheme.Accent.butter
        AvatarPortrait(look: player.displayLook, colorIndex: player.colorIndex, isLarge: size > 70)
            .frame(width: size, height: size)
            .overlay {
                if isHighlighted {
                    Circle()
                        .strokeBorder(ring, lineWidth: max(2, size / 14))
                        .padding(-max(3, size / 10))
                        .shadow(color: ring.opacity(0.6), radius: glow || reduceMotion ? size / 4 : size / 8)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { glow = true }
                        }
                        .onDisappear { glow = false }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if player.isBot && size >= 24 {
                    BotBadge(size: max(12, size * 0.36))
                        .offset(x: -size * 0.06, y: size * 0.06)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(player.isBot ? "\(player.name), computer player" : player.name))
    }
}

/// The "computer player" mark: a `cpu` symbol in a small ink circle with a chalk edge. `PlayerAvatarView` adds it by itself; use
/// it directly next to a bot's name where no avatar is shown.
public struct BotBadge: View {
    /// Diameter in points.
    public let size: CGFloat

    /// Creates a badge.
    public init(size: CGFloat = 18) { self.size = size }

    /// The view content.
    public var body: some View {
        Image(systemName: "cpu")
            .font(.system(size: size * 0.6, weight: .bold))
            .foregroundStyle(KitchenPalette.chalk.color)
            .frame(width: size, height: size)
            .background(AppTheme.Ink.onFill.opacity(0.88), in: .circle)
            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: max(1, size / 12)) }
            .accessibilityLabel(Text("Computer player"))
    }
}

/// A podium medal: `medal.fill` in solid gold, silver or bronze (no gradient).
public struct MedalView: View {
    /// Which medal.
    public let medal: Medal
    /// Point size of the symbol.
    public let size: CGFloat

    /// Creates a medal.
    public init(_ medal: Medal, size: CGFloat = 28) {
        self.medal = medal
        self.size = size
    }

    /// The view content.
    public var body: some View {
        let c = medal.rgb
        Image(systemName: Medal.symbol)
            .font(.system(size: size))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b))
            .accessibilityLabel(Text("\(medal.name) medal"))
    }
}

/// The top zone of the game template: every player's avatar, name and badge (cards left, score, chips…),
/// a glowing ring on whose turn it is and a "You" marker on this device's player. Scrolls when crowded.
///
///     PlayerStrip(players: context.players, current: view.turn,
///                 badges: view.cardCounts.mapValues { "\($0) cards" }, me: context.me)
public struct PlayerStrip: View {
    /// Players in seat order.
    public let players: [PlayerInfo]
    /// Whose turn it is, if anyone's.
    public let current: PlayerID?
    /// Short badge text per player, e.g. "5 cards" or "120".
    public let badges: [PlayerID: String]
    /// This device's player.
    public let me: PlayerID?
    /// Players whose badge is drawn grey instead of in their color (out of the game, or left).
    public let mutedBadges: Set<PlayerID>

    /// Creates a strip.
    public init(players: [PlayerInfo], current: PlayerID? = nil, badges: [PlayerID: String] = [:], me: PlayerID? = nil,
                mutedBadges: Set<PlayerID> = []) {
        self.players = players
        self.current = current
        self.badges = badges
        self.me = me
        self.mutedBadges = mutedBadges
    }

    /// The view content.
    public var body: some View {
        // Centered when everyone fits; then a tighter row (six players with "4 cards" badges overflowed a
        // 402 pt phone by a few points and scrolled the last seat away); scrolls only when even that is too wide.
        ViewThatFits(in: .horizontal) {
            row(compact: false).frame(maxWidth: .infinity)
            row(compact: true).frame(maxWidth: .infinity)
            ScrollView(.horizontal) { row(compact: true) }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
        }
        .animation(AppTheme.Motion.state, value: current)
    }

    private func row(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s) {
            ForEach(players) { player in
                PlayerStripItem(player: player, isCurrent: player.id == current,
                                badge: badges[player.id], isMe: player.id == me,
                                isMuted: mutedBadges.contains(player.id), avatarSize: compact ? 42 : 48)
            }
        }
        .padding(.horizontal, compact ? AppTheme.Spacing.s : AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.s)
    }
}

private struct PlayerStripItem: View {
    let player: PlayerInfo
    let isCurrent: Bool
    let badge: String?
    let isMe: Bool
    var isMuted = false
    var avatarSize: CGFloat = 48

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs / 2) {
            PlayerAvatarView(player: player, size: avatarSize, isHighlighted: isCurrent)
                .playerMark(colorIndex: player.colorIndex, avatarSize: avatarSize)
                .scaleEffect(isCurrent ? 1.08 : 1)
                .overlay(alignment: .bottom) {
                    if isMe {
                        Text("YOU")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(buttonPaletteIndex: player.colorIndex), in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                            .offset(y: 6)
                    }
                }
            Text(player.name)
                .font(.caption.weight(isCurrent ? .bold : .medium))
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                // A twelve-letter name ("Snazzy Sloth") is a few points over the cap: shrink a little before cutting.
                .minimumScaleFactor(0.8)
                .frame(maxWidth: 76)
                .padding(.top, isMe ? AppTheme.Spacing.xs / 2 : 0)
            if let badge {
                Text(badge)
                    .font(.ktg(.caption2, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 2)
                    .foregroundStyle(isMuted ? AppTheme.Ink.secondary : AppTheme.Ink.primary)
                    .background(isMuted ? AppTheme.Surface.oat.opacity(0.6) : AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                    .overlay {
                        if !isMuted {
                            Capsule().strokeBorder(Color(adaptivePaletteIndex: player.colorIndex).opacity(0.55), lineWidth: 1)
                        }
                    }
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
    }

    private var label: String {
        var parts = [isMe ? "\(player.name), you" : player.name]
        if player.isBot { parts.append("computer player") }
        if let badge { parts.append(badge) }
        if isCurrent { parts.append("their turn") }
        return parts.joined(separator: ", ")
    }
}
#endif
