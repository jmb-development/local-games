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
    @State private var showingRules = false
    @State private var confirmingLeave = false
    @State private var kickTarget: PlayerInfo?
    /// The host has been alone for a while: offer Local Network help (a denied permission is silent).
    @State private var aloneForAWhile = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How long a host waits alone before the lobby suggests the Local Network setting.
    static let aloneHelpDelay: Duration = .seconds(20)

    private var host: HostSession? { session as? HostSession }
    private var lobby: LobbyState { session.lobby }
    private var hostName: String { lobby.host?.name ?? "the host" }

    var body: some View {
        List {
            if model.isOnSharePlay {
                Section {
                    SharePlayBadge()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            if let host, let error = host.transport.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if waitingForFriends, aloneForAWhile {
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
                    playerRow(player)
                }
                if let host, canOfferBots(host) {
                    addBotMenu(host)
                }
                if waitingForFriends {
                    WaitingForFriendsRow()
                }
            } header: {
                Text(LobbyText.playerCount(lobby, game: session.selectedGame?.info))
            } footer: {
                if host != nil && lobby.players.count < lobby.maxPlayers && model.isOnSharePlay {
                    Text("Everyone on the call can join from the SharePlay prompt, or by tapping SharePlay at the top of FaceTime.")
                } else if host != nil && lobby.players.count < lobby.maxPlayers {
                    Text("Friends nearby can tap Join and pick \u{201C}\(lobby.sessionName)\u{201D}.")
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
        }
        .safeAreaBar(edge: .bottom) { actionBar }
        .sheet(isPresented: $pickingGame) {
            if let host {
                GamePickerSheet(games: host.games, selectedID: lobby.selectedGameID,
                                playerCount: lobby.players.count) { id in host.selectGame(id) }
            }
        }
        .sheet(isPresented: $showingRules) {
            if let game = session.selectedGame { RulesSheet(info: game.info) }
        }
        .confirmationDialog(leaveTitle, isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(host == nil ? "Leave" : humanCount == 1 ? "Close" : "End for everyone", role: .destructive) {
                model.leaveSession()
            }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(leaveMessage)
        }
        .confirmationDialog("Remove \(kickTarget?.name ?? "player")?",
                            isPresented: Binding(get: { kickTarget != nil }, set: { if !$0 { kickTarget = nil } }),
                            titleVisibility: .visible, presenting: kickTarget) { player in
            Button("Remove \(player.name)", role: .destructive) { host?.kick(player.id) }
        }
        .task(id: humanCount == 1) {
            aloneForAWhile = false
            guard host != nil, humanCount == 1 else { return }
            try? await Task.sleep(for: Self.aloneHelpDelay)
            if !Task.isCancelled { aloneForAWhile = true }
        }
        // A light tap when someone joins (not when someone leaves).
        .sensoryFeedback(trigger: lobby.players.count) { old, new in
            new > old ? SensoryFeedback.impact(weight: .light) : nil
        }
    }

    private var humanCount: Int { lobby.players.filter { !$0.isBot }.count }

    /// The host alone has nobody to end it for, so it is just closing.
    private var leaveTitle: String {
        guard host != nil else { return "Leave the game?" }
        return humanCount == 1 ? "Close this game?" : "End the game for everyone?"
    }

    private var leaveMessage: String {
        guard host != nil else { return "You can join again while \(hostName) is still playing." }
        return humanCount == 1 ? "You'll go back to the games." : "Everyone goes back home."
    }

    /// The host is the only person here, nearby (not on a FaceTime call), in a lobby others can join.
    private var waitingForFriends: Bool {
        host != nil && !model.isOnSharePlay && lobby.maxPlayers > 1 && humanCount == 1 && host?.isVsComputer != true
    }

    @ViewBuilder
    private func playerRow(_ player: PlayerInfo) -> some View {
        let canRemove = host != nil && player.id != session.me.id
        LobbyPlayerRow(player: player, isHost: player.id == lobby.hostID, isMe: player.id == session.me.id,
                       skill: lobby.botSkill(player.id) ?? host?.botSkills[player.id],
                       skillOptions: host != nil && player.isBot ? skillOptions : [],
                       onSkill: { skill in host?.setBotSkill(player.id, skill) },
                       onRemove: { remove(player) })
            .swipeActions(edge: .trailing) {
                if canRemove {
                    Button("Remove", systemImage: "person.fill.xmark", role: .destructive) { remove(player) }
                }
            }
            .contextMenu {
                if canRemove {
                    Button(player.isBot ? "Remove computer player" : "Remove from game",
                           systemImage: "person.fill.xmark", role: .destructive) {
                        remove(player)
                    }
                }
            }
    }

    /// Bots are removed at once; people get a confirmation.
    private func remove(_ player: PlayerInfo) {
        if player.isBot { host?.removeBot(player.id) } else { kickTarget = player }
    }

    /// "Add computer player" shows while a seat is free and the chosen game (if any) has computer players.
    private func canOfferBots(_ host: HostSession) -> Bool {
        guard host.canAddBot, phaseAllowsEditing else { return false }
        if let game = session.selectedGame { return game.supportsBots && lobby.players.count < game.info.maxPlayers }
        return host.games.contains(where: \.supportsBots)
    }

    private var phaseAllowsEditing: Bool { !lobby.isGameInProgress }

    /// The difficulties the selected game offers with the skill each means here. Adaptive is dropped when its
    /// stored level equals a preset, so no two rows share a skill (a Picker needs distinct tags).
    private var difficultyOptions: [(option: BotDifficulty, skill: BotSkill)] {
        var seen = Set<BotSkill>()
        let rows = BotDifficulty.choices(for: session.selectedGame?.info).map { option in
            (option: option, skill: model.botSkill(option, gameID: lobby.selectedGameID))
        }
        // Presets first, so a coinciding Adaptive row is the one dropped; then restore the usual order.
        let kept = (rows.filter { $0.option != .adaptive } + rows.filter { $0.option == .adaptive })
            .filter { seen.insert($0.skill).inserted }
        return rows.filter { row in kept.contains { $0.option == row.option } }
    }

    /// `difficultyOptions` as menu rows.
    private var skillOptions: [SkillOption] {
        difficultyOptions.map { row in
            SkillOption(title: row.option == .adaptive ? "Adaptive (\(BotDifficulty.label(for: row.skill)))" : row.option.title,
                        symbol: row.option.symbol, skill: row.skill)
        }
    }

    private func addBotMenu(_ host: HostSession) -> some View {
        Menu {
            ForEach(skillOptions) { row in
                Button(row.title, systemImage: row.symbol) { host.addBot(skill: row.skill) }
            }
        } label: {
            Label("Add computer player", systemImage: "cpu")
                .font(.headline)
                .fontDesign(.rounded)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private var gameRow: some View {
        if let game = session.selectedGame {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                HStack(spacing: AppTheme.Spacing.s) {
                    Image(systemName: game.info.symbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(AppTheme.color(for: game.info).gradient)
                        .frame(width: 60, height: 60)
                        .background(AppTheme.color(for: game.info).gradient.opacity(0.25),
                                    in: .rect(cornerRadius: AppTheme.Radius.small))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.info.title).font(.headline).fontDesign(.rounded)
                        Text(game.info.tagline).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        InfoPill(text: game.info.playersText, systemImage: "person.2.fill")
                    }
                    Spacer(minLength: 0)
                }
                GlassEffectContainer(spacing: AppTheme.Spacing.xs) {
                    // One line normally; stacked at accessibility text sizes so labels never break.
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppTheme.Spacing.xs))
                        : AnyLayout(HStackLayout(spacing: AppTheme.Spacing.xs))
                    layout { gameButtons(game) }
                        .labelStyle(.titleAndIcon)
                        .controlSize(.large)
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 4)
        } else if host != nil {
            // The big button at the bottom is the one way to pick; this row just says where things stand.
            Label("No game yet", systemImage: "square.grid.2x2")
                .foregroundStyle(.secondary)
        } else {
            Label("\(hostName) is choosing a game\u{2026}", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func gameButtons(_ game: AnyGame) -> some View {
        Button("How to play", systemImage: "questionmark.circle") { showingRules = true }
            .buttonStyle(.glass)
            .fixedSize(horizontal: true, vertical: false)
        if host != nil {
            Button("Change", systemImage: "arrow.left.arrow.right") { pickingGame = true }
                .buttonStyle(.glass)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(Text("Change game"))
        }
    }

    @ViewBuilder
    private var actionBar: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            if let host {
                if session.selectedGame == nil {
                    Button {
                        pickingGame = true
                    } label: {
                        Label("Choose a game", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.bigPrimary(tint: AppTheme.accent))
                } else {
                    if let reason = host.startBlockedReason {
                        Text(reason)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .id(reason)
                            .transition(.opacity)
                    }
                    Button {
                        host.startGame()
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
                    .disabled(!host.canStart)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(LobbyText.clientWaiting(lobby, game: session.selectedGame?.info))
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, AppTheme.Spacing.l)
                .padding(.vertical, AppTheme.Spacing.s)
                .frame(maxWidth: .infinity, minHeight: 56)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .animation(.snappy, value: host?.startBlockedReason)
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
    }
}

/// One difficulty in a computer player's menu.
private struct SkillOption: Identifiable {
    let title: String
    let symbol: String
    let skill: BotSkill
    var id: String { title }
}

/// Shown while the host waits alone nearby: a small radar and a plain line.
private struct WaitingForFriendsRow: View {
    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            RadarView()
                .scaleEffect(0.3)
                .frame(width: 66, height: 66)
            Text("Waiting for friends to join\u{2026}")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One player in the lobby list. Computer players show "Computer"; the host gets a difficulty menu, everyone
/// else sees the difficulty in the caption.
private struct LobbyPlayerRow: View {
    let player: PlayerInfo
    let isHost: Bool
    let isMe: Bool
    var skill: BotSkill?
    /// Non-empty for the host looking at a computer player: shows the difficulty menu.
    var skillOptions: [SkillOption] = []
    var onSkill: (BotSkill) -> Void = { _ in }
    var onRemove: () -> Void = {}

    private var skillLabel: String? { skill.map(BotDifficulty.label(for:)) }

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            PlayerAvatarView(player: player, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.name).font(.headline).fontDesign(.rounded)
                if isMe { Text("You").font(.caption.weight(.semibold)).foregroundStyle(Color(player: player)) }
                if player.isBot {
                    Text(skillOptions.isEmpty ? (skillLabel.map { "Computer \u{00B7} \($0)" } ?? "Computer") : "Computer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if player.isBot, !skillOptions.isEmpty {
                skillMenu
            }
            if isHost {
                Image(systemName: "crown.fill")
                    .foregroundStyle(Color(paletteIndex: 3))
                    .font(.title3)
                    .accessibilityLabel(Text("Host"))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: skillOptions.isEmpty ? .combine : .contain)
    }

    private var skillMenu: some View {
        Menu {
            Picker("Difficulty", selection: Binding(get: { skill ?? .medium }, set: onSkill)) {
                ForEach(skillOptions) { row in
                    Label(row.title, systemImage: row.symbol).tag(row.skill)
                }
            }
            .pickerStyle(.inline)
            Button("Remove", systemImage: "person.fill.xmark", role: .destructive, action: onRemove)
        } label: {
            HStack(spacing: 4) {
                Text(skillLabel ?? "Medium")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .lineLimit(1)
            .frame(minHeight: 32)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.regular)
        .fixedSize()
        .accessibilityLabel(Text("Difficulty, \(skillLabel ?? "Medium")"))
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
