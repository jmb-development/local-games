#if os(iOS)
import SwiftUI
import GameCore

/// A player's avatar symbol in a circle of their palette color. `isHighlighted` adds a glowing ring (whose turn it is).
/// Computer players get a small "cpu" badge, so they read as bots everywhere avatars appear.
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
        let color = Color(player: player)
        Image(systemName: PlayerAvatar.sanitized(player.avatar))
            .font(.system(size: size * 0.46, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Color.readableText(onPaletteIndex: player.colorIndex))
            .frame(width: size, height: size)
            .background(color.gradient, in: .circle)
            .overlay {
                Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: max(1, size / 22))
            }
            .overlay {
                if isHighlighted {
                    Circle()
                        .strokeBorder(color, lineWidth: max(2, size / 14))
                        .padding(-max(3, size / 10))
                        .shadow(color: color.opacity(0.9), radius: glow ? size / 4 : size / 10)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { glow = true }
                        }
                        .onDisappear { glow = false }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if player.isBot && size >= 24 {
                    BotBadge(size: max(12, size * 0.36))
                        .offset(x: size * 0.06, y: size * 0.06)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(player.isBot ? "\(player.name), computer player" : player.name))
    }
}

/// The "computer player" mark: a `cpu` symbol in a small dark circle. `PlayerAvatarView` adds it by itself; use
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
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.black.opacity(0.75), in: .circle)
            .overlay { Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: max(1, size / 12)) }
            .accessibilityLabel(Text("Computer player"))
    }
}

/// A podium medal: `medal.fill` tinted gold, silver or bronze.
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
            .foregroundStyle(Color(red: c.r, green: c.g, blue: c.b).gradient)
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
        .animation(.snappy, value: current)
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
                .scaleEffect(isCurrent ? 1.08 : 1)
                .overlay(alignment: .bottom) {
                    if isMe {
                        Text("YOU")
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(buttonPaletteIndex: player.colorIndex), in: .capsule)
                            .offset(y: 6)
                    }
                }
            Text(player.name)
                .font(.caption.weight(isCurrent ? .bold : .medium))
                .fontDesign(.rounded)
                .lineLimit(1)
                .frame(maxWidth: 76)
                .padding(.top, isMe ? AppTheme.Spacing.xs / 2 : 0)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 2)
                    .foregroundStyle(isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .background(isMuted ? Color.secondary.opacity(0.2) : Color(player: player).opacity(0.2), in: .capsule)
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
