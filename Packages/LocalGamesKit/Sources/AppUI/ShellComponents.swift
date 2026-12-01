#if os(iOS)
import SwiftUI
import GameCore

// Small building blocks shared by the app shell's screens (Home, Host, Join, Lobby, sheets, results), in the Game
// Box style (docs/ART_DIRECTION.md 5): printed paper with ink outlines and hard shadows, all opaque.

// MARK: - Info card

/// A printed card that explains something: a small icon tile, a bold title, a secondary line and optional
/// actions under it. Used for help, errors and "you're on FaceTime" notes. Opaque content, never glass.
///
///     InfoCard(systemImage: "wifi.exclamationmark", tint: AppTheme.Accent.tomato, title: "Can't see anyone?",
///              message: "Turn on Local Network…") { Button("Open Settings") { … }.buttonStyle(.capsuleSecondary) }
struct InfoCard<Actions: View>: View {
    let systemImage: String
    let tint: Color
    let title: String
    let message: String?
    let actions: Actions

    init(systemImage: String, tint: Color, title: String, message: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: systemImage, tint: tint, size: 40)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text(title)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let message {
                        Text(message)
                            .textRole(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .contain)
    }
}

extension InfoCard where Actions == EmptyView {
    init(systemImage: String, tint: Color, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, tint: tint, title: title, message: message) { EmptyView() }
    }
}

// MARK: - Numbered steps

/// One step of a short how-to: the number on an ink stamp, then the text (with an optional symbol for the idea).
struct StepRow: View {
    let number: Int
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
            Text("\(number)")
                .font(.ktgDisplay(.footnote))
                .foregroundStyle(AppTheme.Stamp.label)
                .frame(width: 24, height: 24)
                .background(AppTheme.Stamp.fill, in: .rect(cornerRadius: AppTheme.Radius.tiny, style: .continuous))
                .accessibilityHidden(true)
            Text(text)
                .font(.ktg(.subheadline))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.ktg(.subheadline, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Step \(number). \(text)"))
    }
}

// MARK: - Empty seat

/// An open seat in the lobby: an oat well with a dashed hairline and `person.badge.plus`. The icon pulses while
/// `waiting` (only while actually waiting on someone; off under Reduce Motion).
struct EmptySeatWell: View {
    let text: String
    var waiting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "person.badge.plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: waiting && !reduceMotion)
                .frame(width: 44, height: 44)
                .background(AppTheme.Surface.card.opacity(0.6), in: .circle)
            Text(text)
                .font(.ktg(.subheadline, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                .strokeBorder(AppTheme.Line.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Waiting capsule (floating)

/// The floating "waiting for the host" bar at the bottom of the lobby and results: a spinner and a line of text on
/// a printed paper card.
struct WaitingCapsule: View {
    let text: String

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            ProgressView()
                .tint(AppTheme.Ink.secondary)
            Text(text)
                .font(.ktg(.subheadline, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, minHeight: 56)
        .cardSurface(radius: AppTheme.Radius.tile)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lists

extension View {
    /// A List row drawn as its own tile: no system background or separator, 4 pt above and below (so tiles sit
    /// 8 pt apart and a selection outline has room), gutter-wide sides.
    func shellListRow(horizontal: CGFloat = AppTheme.Spacing.gutter) -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: AppTheme.Spacing.xxs, leading: horizontal,
                                      bottom: AppTheme.Spacing.xxs, trailing: horizontal))
    }

    /// A List row on the cream card colour, for Form / inset-grouped lists that keep their native rows.
    func creamListRow() -> some View {
        listRowBackground(AppTheme.Surface.card)
    }
}

/// A List section heading in the eyebrow role ("GAME", "PLAYERS").
struct EyebrowHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.eyebrow)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Game summary

/// A game's saucer, title, tagline and player range, as shown at the top of the lobby, the computer setup and
/// other places that are "about" one game.
struct GameSummaryRow: View {
    let info: GameInfo
    var saucerSize: CGFloat = 56
    var showsPills = true

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
            SaucerTile(systemImage: info.symbol, tint: AppTheme.color(for: info), size: saucerSize)
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                Text(info.title)
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                Text(info.tagline)
                    .textRole(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if showsPills {
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        InfoPill(text: info.playersText, systemImage: "person.2.fill")
                        InfoPill(text: info.minutesText, systemImage: "clock.fill")
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
