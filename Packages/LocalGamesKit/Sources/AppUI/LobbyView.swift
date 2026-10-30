#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// The lobby, shared by host and clients: session name, players (avatar, colour, host crown), the chosen game,
/// host controls (pick game, remove players, Start with the reason it's disabled), "waiting for host" for
/// clients, and Leave with confirmation. Lives inside `SessionContainerView`'s navigation stack.
struct LobbyView: View {
    let model: AppModel
    let session: any PlaySession
    @State private var pickingGame = false
    @State private var confirmingLeave = false
    @State private var kickTarget: PlayerInfo?
    @State private var startTick = 0
    /// The host has been alone for a while: offer Local Network help (a denied permission is silent).
    @State private var aloneForAWhile = false

    /// How long a host waits alone before the lobby suggests the Local Network setting.
    static let aloneHelpDelay: Duration = .seconds(20)

    private var host: HostSession? { session as? HostSession }
    private var lobby: LobbyState { session.lobby }

    var body: some View {
        List {
            if let host, let error = host.transport.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if host != nil, lobby.maxPlayers > 1, lobby.players.count == 1, aloneForAWhile {
                Section {
                    LocalNetworkHelpCard(title: "Friends can't find your game?")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                gameRow
            } header: {
                Text("Game")
            }
            Section {
                ForEach(lobby.players) { player in
                    LobbyPlayerRow(player: player, isHost: player.id == lobby.hostID, isMe: player.id == session.me.id)
                        .swipeActions(edge: .trailing) {
                            if host != nil && player.id != session.me.id {
                                Button("Remove", systemImage: "person.fill.xmark", role: .destructive) { kickTarget = player }
                            }
                        }
                        .contextMenu {
                            if host != nil && player.id != session.me.id {
                                Button("Remove from session", systemImage: "person.fill.xmark", role: .destructive) {
                                    kickTarget = player
                                }
                            }
                        }
                }
            } header: {
                Text(LobbyText.playerCount(lobby, game: session.selectedGame?.info))
            } footer: {
                if host != nil && lobby.players.count < lobby.maxPlayers {
                    Text("Friends nearby can tap Join a game and pick “\(lobby.sessionName)”.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { AppBackground() }
        .animation(.snappy, value: lobby.players)
        .navigationTitle(lobby.sessionName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Leave", systemImage: "xmark") { confirmingLeave = true }
            }
            if host != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Pick game", systemImage: "gamecontroller.fill") { pickingGame = true }
                }
            }
        }
        .safeAreaBar(edge: .bottom) { actionBar }
        .sheet(isPresented: $pickingGame) {
            if let host {
                GamePickerSheet(games: host.games, selectedID: lobby.selectedGameID,
                                playerCount: lobby.players.count) { id in host.selectGame(id) }
            }
        }
        .confirmationDialog(host != nil ? "End the session?" : "Leave the session?",
                            isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(host != nil ? "End for everyone" : "Leave", role: .destructive) { model.leaveSession() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(host != nil ? "Everyone in the lobby goes back home." : "You can join again while the host is still here.")
        }
        .confirmationDialog("Remove \(kickTarget?.name ?? "player")?",
                            isPresented: Binding(get: { kickTarget != nil }, set: { if !$0 { kickTarget = nil } }),
                            titleVisibility: .visible, presenting: kickTarget) { player in
            Button("Remove \(player.name)", role: .destructive) { host?.kick(player.id) }
        }
        .task(id: lobby.players.count == 1) {
            aloneForAWhile = false
            guard host != nil, lobby.players.count == 1 else { return }
            try? await Task.sleep(for: Self.aloneHelpDelay)
            if !Task.isCancelled { aloneForAWhile = true }
        }
        .sensoryFeedback(.success, trigger: startTick)
        .sensoryFeedback(.impact(weight: .light), trigger: lobby.players.count)
    }

    @ViewBuilder
    private var gameRow: some View {
        if let game = session.selectedGame {
            HStack(spacing: 14) {
                Image(systemName: game.info.symbol)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(AppTheme.color(for: game.info).gradient)
                    .frame(width: 60, height: 60)
                    .background(AppTheme.color(for: game.info).gradient.opacity(0.25), in: .rect(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.info.title).font(.headline).fontDesign(.rounded)
                    Text(game.info.tagline).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    InfoPill(text: game.info.playersText, systemImage: "person.2.fill")
                }
                Spacer(minLength: 0)
                if host != nil {
                    Button("Change") { pickingGame = true }
                        .buttonStyle(.glass)
                }
            }
            .padding(.vertical, 4)
        } else if host != nil {
            Button {
                pickingGame = true
            } label: {
                Label("Pick a game", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .fontDesign(.rounded)
            }
        } else {
            Label("The host hasn't picked a game yet", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var actionBar: some View {
        VStack(spacing: 6) {
            if let host {
                if let reason = host.startBlockedReason {
                    Text(reason)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button {
                    if host.startGame() { startTick += 1 }
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                .disabled(!host.canStart)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(LobbyText.clientWaiting(lobby, game: session.selectedGame?.info))
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// One player in the lobby list.
private struct LobbyPlayerRow: View {
    let player: PlayerInfo
    let isHost: Bool
    let isMe: Bool

    var body: some View {
        HStack(spacing: 14) {
            PlayerAvatarView(player: player, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.name).font(.headline).fontDesign(.rounded)
                if isMe { Text("You").font(.caption.weight(.semibold)).foregroundStyle(Color(player: player)) }
            }
            Spacer(minLength: 0)
            if isHost {
                Image(systemName: "crown.fill")
                    .foregroundStyle(Color(paletteIndex: 3))
                    .font(.title3)
                    .accessibilityLabel(Text("Host"))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Host's game chooser; games that don't fit the current player count are marked but still selectable
/// (more friends may be on their way).
struct GamePickerSheet: View {
    let games: [AnyGame]
    let selectedID: String?
    let playerCount: Int
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(games) { game in
                Button {
                    onSelect(game.id)
                    dismiss()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: game.info.symbol)
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(AppTheme.color(for: game.info))
                            .frame(width: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.info.title).font(.headline).fontDesign(.rounded).foregroundStyle(Color.primary)
                            Text(game.info.playerCountProblem(playerCount) ?? game.info.playersText)
                                .font(.subheadline)
                                .foregroundStyle(game.info.playerCountProblem(playerCount) == nil ? Color.secondary : Color.orange)
                        }
                        Spacer(minLength: 0)
                        if game.id == selectedID {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent).font(.title2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Pick a game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
