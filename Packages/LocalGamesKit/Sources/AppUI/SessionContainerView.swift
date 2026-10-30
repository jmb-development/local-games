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

    var body: some View {
        NavigationStack {
            content
                .overlay(alignment: .top) {
                    ToastOverlay(session: session, players: model.rosterForStandings(lobby: session.lobby.players))
                }
                .overlay {
                    if let client = active.client, client.isReconnecting {
                        ReconnectingOverlay(hostName: client.hostPeer?.displayName) { model.leaveSession() }
                            .transition(.opacity)
                    }
                }
        }
        .sessionHaptics(session)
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
                JoiningView(hostName: client.hostPeer?.displayName) { model.leaveSession() }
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
            DisconnectedView(message: session.connectionError) { model.closeSession() }
        }
    }
}

/// Waiting for the host's welcome after the radio connected.
private struct JoiningView: View {
    let hostName: String?
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            RadarView()
            Text(title)
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Button("Cancel", action: onCancel)
                .buttonStyle(.bigSecondary)
                .frame(maxWidth: 240)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
    }

    private var title: String {
        guard let hostName else { return "Joining…" }
        return "Joining \(hostName)…"
    }
}

/// The link to the host dropped; the session is finding it again. Covers the game so taps don't go nowhere.
private struct ReconnectingOverlay: View {
    let hostName: String?
    let onLeave: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text("Reconnecting to \(hostName ?? "the host")…")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Text("Keep this app open and stay close to the host.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Leave", action: onLeave)
                .buttonStyle(.bigSecondary)
                .frame(maxWidth: 240)
        }
        .padding(24)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(24)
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
        VStack(spacing: 16) {
            Image(systemName: game?.info.symbol ?? "gamecontroller.fill")
                .font(.system(size: 60, weight: .semibold))
                .foregroundStyle(game.map { AppTheme.color(for: $0.info) } ?? Color.accentColor)
                .accessibilityHidden(true)
            Text("Starting \(game?.info.title ?? "the game")…")
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
            ProgressView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
    }
}

/// The session ended: kicked, host left, lost connection or version mismatch.
private struct DisconnectedView: View {
    let message: String?
    let onClose: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("The session ended", systemImage: "wifi.slash")
        } description: {
            Text(message ?? "Thanks for playing!")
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
