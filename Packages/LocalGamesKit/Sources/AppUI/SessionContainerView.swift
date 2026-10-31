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
        .animation(.smooth, value: session.phase.kind)
        .animation(.smooth, value: active.client?.isReconnecting)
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
            Text(title)
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Button("Cancel", action: onCancel)
                .buttonStyle(.bigSecondary)
                .frame(maxWidth: 240)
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

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            ProgressView()
                .controlSize(.large)
            Text("Reconnecting to \(hostName ?? "the host")\u{2026}")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Text(isOnSharePlay ? "Keep this app open and stay on the FaceTime call."
                               : "Keep this app open and stay close to \(hostName ?? "the host").")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Leave", action: onLeave)
                .buttonStyle(.bigSecondary)
                .frame(maxWidth: 240)
        }
        .padding(AppTheme.Spacing.xl)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.sheet))
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.35))
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Between the host's "start" and the first views.
private struct StartingView: View {
    let game: AnyGame?

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            Image(systemName: game?.info.symbol ?? "gamecontroller.fill")
                .font(.system(size: 60, weight: .semibold))
                .foregroundStyle(game.map { AppTheme.color(for: $0.info) } ?? Color.accentColor)
                .accessibilityHidden(true)
            Text("Starting \(game?.info.title ?? "the game")\u{2026}")
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
            ProgressView()
        }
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
                      subtitle: "You and \(host) have different versions of Local Games. Update both phones, then join again.")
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
        ContentUnavailableView {
            Label(ending.title, systemImage: ending.symbol)
        } description: {
            if let subtitle = ending.subtitle { Text(subtitle) }
        } actions: {
            Button(action: onClose) {
                Label("Back to home", systemImage: "house.fill")
            }
            .buttonStyle(.bigPrimary)
            .frame(maxWidth: 280)
        }
        .background { AppBackground() }
    }
}
#endif
