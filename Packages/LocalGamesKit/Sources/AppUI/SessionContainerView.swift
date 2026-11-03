#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// The full-screen session: switches on `session.phase` — lobby, starting, playing, game over, disconnected —
/// and layers toasts and game haptics over every phase.
struct SessionContainerView: View {
    let model: AppModel
    let active: ActiveSession

    private var session: any PlaySession { active.session }

    /// The host's name as players know it: the lobby's host first, else the name its phone advertised.
    private var hostName: String? {
        session.lobby.host?.name ?? active.client?.hostPeer?.displayName
    }

    var body: some View {
        NavigationStack {
            content
                .overlay(alignment: .top) {
                    ToastOverlay(session: session, players: model.rosterForStandings(lobby: session.lobby.players))
                }
                .overlay {
                    if let client = active.client, client.isReconnecting {
                        ReconnectingOverlay(hostName: hostName, isOnSharePlay: model.isOnSharePlay) {
                            model.leaveSession()
                        }
                        .transition(.opacity)
                    }
                }
        }
        .sessionHaptics(session)
        // Every phone feels the game begin, not just the host's.
        .sensoryFeedback(trigger: session.phase.kind == .playing) { old, new in
            !old && new ? SensoryFeedback.start : nil
        }
        .onChange(of: session.lobby.players, initial: true) { _, players in model.remember(players) }
        .onChange(of: session.phase) { _, phase in
            if let runtime = phase.runtime { model.remember(runtime.players) }
        }
        .animation(AppTheme.Motion.screen, value: session.phase.kind)
        .animation(AppTheme.Motion.screen, value: active.client?.isReconnecting)
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .lobby:
            if let client = active.client, !client.hasJoined {
                JoiningView(hostName: hostName) { model.leaveSession() }
            } else {
                LobbyView(model: model, session: session)
            }
        case .starting:
            StartingView(game: session.selectedGame)
        case let .playing(game, runtime):
            GameContainerView(model: model, session: session, game: game, runtime: runtime)
        case let .gameOver(game, result):
            GameOverView(model: model, session: session, game: game, result: result)
        case .disconnected:
            DisconnectedView(ending: SessionEnding(reason: active.client?.endReason, message: session.connectionError,
                                                   hostName: hostName, isOnSharePlay: model.isOnSharePlay)) {
                model.closeSession()
            }
        }
    }
}

/// Waiting for the host's welcome after the radio connected.
private struct JoiningView: View {
    let hostName: String?
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            RadarView()
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(title)
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                Text("The lobby opens as soon as you're in.")
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Cancel", action: onCancel)
                .buttonStyle(.capsuleSecondary)
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
    }

    private var title: String {
        guard let hostName else { return "Joining\u{2026}" }
        return "Joining \(hostName)\u{2026}"
    }
}

/// The link to the host dropped; the session is finding it again. Covers the game so taps don't go nowhere.
private struct ReconnectingOverlay: View {
    let hostName: String?
    let isOnSharePlay: Bool
    let onLeave: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Over a landscape game (375 pt tall) with large text the card can be taller than the screen: scroll then.
        ViewThatFits(in: .vertical) {
            card
            ScrollView { card }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A warm scrim, never black.
        .background(KitchenPalette.contact.color.opacity(0.35))
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.terracotta)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .frame(width: 64, height: 64)
                .background(AppTheme.Surface.oat, in: .circle)
            Text("Reconnecting to \(hostName ?? "the host")\u{2026}")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
            Text(isOnSharePlay ? "Keep this app open and stay on the FaceTime call."
                               : "Keep this app open and stay close to \(hostName ?? "the host").")
                .textRole(.secondary)
                .multilineTextAlignment(.center)
            Button("Leave", action: onLeave)
                .buttonStyle(.capsuleSecondary)
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: 360)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
    }
}

/// Between the host's "start" and the first views.
private struct StartingView: View {
    let game: AnyGame?

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            SaucerTile(systemImage: game?.info.symbol ?? "gamecontroller.fill",
                       tint: game.map { AppTheme.color(for: $0.info) } ?? AppTheme.accent, size: 112)
            Text("Starting \(game?.info.title ?? "the game")\u{2026}")
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
            ProgressView()
                .tint(AppTheme.Ink.secondary)
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
    }
}

/// What the "game ended" screen says: a title, a symbol and what to do next.
struct SessionEnding: Equatable {
    let title: String
    let symbol: String
    let subtitle: String?

    /// - Parameters:
    ///   - reason: the client's `endReason`; `nil` for the host or after a normal leave.
    ///   - message: `connectionError`, used when there is no `reason`.
    init(reason: ClientSession.EndReason?, message: String?, hostName: String?, isOnSharePlay: Bool) {
        let host = hostName ?? "the host"
        switch reason ?? message.map(ClientSession.EndReason.other) {
        case .hostEnded:
            self.init(title: "\(host) ended the game", symbol: "house.fill", subtitle: "Thanks for playing!")
        case .removed:
            self.init(title: "You were removed from the game", symbol: "person.fill.xmark",
                      subtitle: "You can still play something else from home.")
        case .lostConnection:
            self.init(title: "Lost connection to \(host)", symbol: "wifi.exclamationmark",
                      subtitle: isOnSharePlay
                        ? "Make sure you both stay on the FaceTime call, then join again."
                        : "Make sure you're both nearby with Wi-Fi or Bluetooth on, then join again.")
        case .versionMismatch:
            self.init(title: "Update needed", symbol: "arrow.down.app",
                      subtitle: "You and \(host) have different versions of KTG. Update both phones, then join again.")
        case .full:
            self.init(title: "This game is full", symbol: "person.3.fill",
                      subtitle: "Ask \(host) to make room, then join again.")
        case let .other(text):
            self.init(title: text, symbol: "exclamationmark.circle", subtitle: "Go back home to try again.")
        case nil:
            self.init(title: "Thanks for playing!", symbol: "house.fill", subtitle: nil)
        }
    }

    init(title: String, symbol: String, subtitle: String?) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
    }
}

/// The session ended: the host ended it, this player was removed, lost connection, or couldn't get in.
private struct DisconnectedView: View {
    let ending: SessionEnding
    let onClose: () -> Void

    var body: some View {
        // Scrolls only when large text makes it taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
    }

    private var content: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            SaucerTile(systemImage: ending.symbol, tint: AppTheme.Ink.secondary, size: 88)
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(ending.title)
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = ending.subtitle {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(action: onClose) {
                Label("Back to home", systemImage: "house.fill")
            }
            .buttonStyle(.capsulePrimary)
            .padding(.top, AppTheme.Spacing.xs)
        }
        .padding(AppTheme.Spacing.xl)
    }
}
#endif
