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
    /// The host has been alone for a while: offer Local Network help (a denied permission is silent).
    @State private var aloneForAWhile = false
    /// Tells the host at once when iOS has denied Local Network access (nobody could find this game).
    @State private var probe = LocalNetworkProbe()
    /// The Wi-Fi radio as the interface list shows it (`WiFiOffCard`).
    @State private var wifi = WiFiRadio.unknown
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long a host waits alone before the lobby suggests the Local Network setting.
    static let aloneHelpDelay: Duration = .seconds(LocalNetworkHelp.hostQuietDelay)

    private var host: HostSession? { session as? HostSession }
    private var lobby: LobbyState { session.lobby }
    private var hostName: String { lobby.host?.name ?? "the host" }

    var body: some View {
        List {
            Section {
                LobbyHeroCard(game: session.selectedGame?.info, isHost: host != nil, hostName: hostName,
                              isOnSharePlay: model.isOnSharePlay, players: lobby.players,
                              openSeats: openSeats, readiness: readiness,
                              onChange: host != nil ? { pickingGame = true } : nil)
                    .shellListRow(horizontal: AppTheme.Spacing.xxs)
            }
            // How to play the chosen game, for everyone while they wait: open the first time, one line after.
            if let game = session.selectedGame {
                Section {
                    LobbyHowToCard(game: game.info,
                                   startsExpanded: LobbyHowTo.startsExpanded(
                                       hasQuickStart: !game.info.quickStart.isEmpty,
                                       hasPlayed: model.hasPlayed(gameID: game.id),
                                       accessibilityText: dynamicTypeSize.isAccessibilitySize))
                        .id(game.id)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            }
            // The selected game's lobby settings (Spoon Ball's difficulty): the host picks, everyone sees the pick.
            if let game = session.selectedGame, !game.settings.isEmpty {
                Section {
                    LobbySettingsCard(settings: game.settings, values: lobby.settings(for: game),
                                      onPick: host != nil && phaseAllowsEditing
                                          ? { id, value in host?.setGameSetting(id, to: value) } : nil)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            }
            // The selected game's choices for this phone (Spoon Ball's pitching): every player picks their own,
            // host or not, kept on this phone only.
            if let game = session.selectedGame {
                let phoneSettings = game.phoneSettings(lobby: lobby.settings(for: game))
                if !phoneSettings.isEmpty {
                    Section {
                        PhoneSettingsCard(settings: phoneSettings)
                            .shellListRow(horizontal: AppTheme.Spacing.xxs)
                    }
                }
            }
            if help == .denied {
                Section {
                    LocalNetworkDeniedCard()
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            } else if !hostsNearby, let host, let error = host.transport.lastError {
                // Nearby, a discovery error goes through the probe's verdict instead (it waits out the prompt).
                Section {
                    InfoCard(systemImage: "exclamationmark.triangle.fill", tint: AppTheme.Accent.tomato, title: error)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            }
            if wifi == .off, waitingForFriends, help != .denied {
                Section {
                    WiFiOffCard()
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            } else if help == .quiet {
                Section {
                    LocalNetworkHelpCard(title: "Friends can't find your game?")
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            }
            Section {
                ForEach(lobby.players) { player in
                    playerRow(player)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                        .transition(.opacity.combined(with: .offset(y: 12)))
                }
                ForEach(0..<openSeats, id: \.self) { i in
                    EmptySeatWell(text: i == 0 ? openSeatText : "Open seat", waiting: i == 0)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
                if let host, canOfferBots(host) {
                    addBotMenu(host)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            } header: {
                EyebrowHeader(LobbyText.playerCount(lobby, game: session.selectedGame?.info))
            } footer: {
                if let invite = inviteSteps, !model.isOnSharePlay {
                    InviteHint(steps: invite)
                        .padding(.top, AppTheme.Spacing.xs)
                }
            }
            // On a call, how the others get in, and the share for anyone who doesn't have KTG yet.
            if model.isOnSharePlay, inviteSteps != nil {
                Section {
                    CallInviteCard(waitingAlone: humanCount == 1)
                        .shellListRow(horizontal: AppTheme.Spacing.xxs)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(AppTheme.Spacing.m)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        // On an iPad the lobby sits in a readable centred column (the backdrop still fills the window). No change
        // on a phone, which is narrower than the column.
        .readableColumn()
        .background { AppBackground() }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: lobby.players)
        .navigationTitle(lobby.sessionName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ChromeLeaveToolbarItem(title: leaveTitle, isPresented: $confirmingLeave) {
                if let standIn = model.standIn {
                    Button(LeaveCopy.leaveButton(standIn: standIn.name)) { model.leaveToStandIn() }
                }
                Button(host == nil ? "Leave" : humanCount == 1 ? "Close" : LeaveCopy.endForEveryone, role: .destructive) {
                    model.leaveSession()
                }
                Button("Stay", role: .cancel) {}
            } message: {
                Text(leaveMessage)
            }
        }
        .safeAreaBar(edge: .bottom) { actionBar }
        .sheet(isPresented: $pickingGame) {
            if let host {
                GamePickerSheet(games: host.games, selectedID: lobby.selectedGameID,
                                playerCount: lobby.players.count) { id in host.selectGame(id) }
            }
        }
        .confirmationDialog(kickTitle, isPresented: kickBinding, titleVisibility: .visible,
                            presenting: kickTarget) { (player: PlayerInfo) in
            kickButton(for: player)
        }
        .onAppear { if hostsNearby { probe.start() } }
        .onDisappear { probe.stop() }
        .watchingWiFi($wifi)
        .localNetworkDeniedScreen(probe: probe, isEnabled: waitingForFriends,
                                  discoveryProblem: hostsNearby ? host?.transport.discoveryProblem : nil) {
            host?.transport.restartDiscovery()   // access works now: clear the old error and advertise again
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

    // The remove-player confirmation's pieces, kept out of `body` so it type-checks quickly.
    private var kickTitle: String { "Remove \(kickTarget?.name ?? "player")?" }

    private var kickBinding: Binding<Bool> {
        Binding(get: { kickTarget != nil }, set: { if !$0 { kickTarget = nil } })
    }

    private func kickButton(for player: PlayerInfo) -> some View {
        Button("Remove \(player.name)", role: .destructive) { host?.kick(player.id) }
    }

    /// The host alone has nobody to end it for, so it is just closing.
    private var leaveTitle: String {
        guard host != nil, model.standIn == nil else { return LeaveCopy.title }
        return humanCount == 1 ? "Close this game?" : "End the game for everyone?"
    }

    private var leaveMessage: String {
        guard host != nil else { return "You can join again while \(hostName) is still playing." }
        if let standIn = model.standIn {
            return LeaveCopy.message(standIn: standIn.name, isPlaying: false, playersLeft: humanCount - 1)
        }
        return humanCount == 1 ? "You'll go back to the games." : "Everyone goes back home."
    }

    /// The host's game is found over the Local Network (not SharePlay, solo or vs computer).
    private var hostsNearby: Bool {
        host != nil && !model.isOnSharePlay && lobby.maxPlayers > 1 && host?.isVsComputer != true
    }

    /// Local Network help for the host: the big card as soon as access looks denied, the softer one after
    /// `aloneHelpDelay` alone.
    private var help: LocalNetworkHelp {
        guard hostsNearby else { return .none }
        return LocalNetworkHelp.card(isDenied: probe.isDenied, quietLongEnough: waitingForFriends && aloneForAWhile)
    }

    /// The host is the only person here, nearby (not on a FaceTime call), in a lobby others can join.
    private var waitingForFriends: Bool {
        host != nil && !model.isOnSharePlay && lobby.maxPlayers > 1 && humanCount == 1 && host?.isVsComputer != true
    }

    /// The host is the only person here (nearby or on a call), in a lobby others can join.
    private var waitingAlone: Bool {
        host != nil && lobby.maxPlayers > 1 && humanCount == 1 && host?.isVsComputer != true
    }

    /// Empty seats to draw: the players the chosen game still needs, or one while the host waits alone.
    private var openSeats: Int {
        guard !lobby.isGameInProgress, host?.isVsComputer != true else { return 0 }
        let missing = max(0, (session.selectedGame?.info.minPlayers ?? 0) - lobby.players.count)
        let seats = max(missing, waitingAlone ? 1 : 0)
        return min(seats, max(0, lobby.maxPlayers - lobby.players.count), 4)
    }

    private var openSeatText: String {
        if host == nil { return "Waiting for more players\u{2026}" }
        return model.isOnSharePlay ? "Waiting for someone on the call to join\u{2026}" : "Waiting for friends to join\u{2026}"
    }

    /// For the host while seats are free: how the others get in.
    private var inviteSteps: [String]? {
        guard host != nil, host?.isVsComputer != true, lobby.players.count < lobby.maxPlayers else { return nil }
        if model.isOnSharePlay {
            return ["Everyone on the call can join from the SharePlay prompt, or by tapping SharePlay at the top of the call."]
        }
        return ["Friends nearby open KTG and tap Join.",
                "They pick \u{201C}\(lobby.sessionName)\u{201D} from the list."]
    }

    @ViewBuilder
    private func playerRow(_ player: PlayerInfo) -> some View {
        let canRemove = host != nil && player.id != session.me.id
        LobbyPlayerRow(player: player, isHost: player.id == lobby.hostID, isMe: player.id == session.me.id,
                       isAway: lobby.awayPlayers.contains { $0.id == player.id },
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
            HStack(spacing: AppTheme.Spacing.s) {
                Image(systemName: "cpu")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(AppTheme.Surface.card.opacity(0.6), in: .circle)
                Text("Add computer player")
                    .font(.ktg(.subheadline, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "plus")
                    .font(.ktg(.subheadline, weight: .bold))
            }
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
        }
        .buttonStyle(.pressable)
    }

    /// Where the lobby stands, for the hero card's status chip: shown to everyone, so the host and the people who
    /// joined see the same "ready" moment.
    private var readiness: LobbyReadiness {
        if lobby.isGameInProgress { return .inProgress }
        guard let game = session.selectedGame else { return .noGame }
        if let host { return host.canStart ? .ready : .waiting(missing: missingPlayers(game.info)) }
        // Clients can't see the host's full check; enough people in the room is what they can tell.
        let missing = missingPlayers(game.info)
        return missing > 0 ? .waiting(missing: missing) : .ready
    }

    /// People the chosen game still needs (players away from the last match don't count).
    private func missingPlayers(_ info: GameInfo) -> Int {
        max(0, info.minPlayers - (lobby.players.count - lobby.awayPlayers.count))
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
                    .buttonStyle(.bigPrimary)
                } else {
                    // The reason sits above the button, never inside it.
                    if let reason = host.startBlockedReason {
                        Text(reason)
                            .font(.ktg(.footnote, weight: .semibold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, AppTheme.Spacing.s)
                            .padding(.vertical, AppTheme.Spacing.xxs)
                            .background(AppTheme.Surface.base.opacity(0.9), in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                            .id(reason)
                            .transition(.opacity)
                    }
                    Button {
                        host.startGame()
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.bigPrimary)
                    .disabled(!host.canStart)
                }
            } else {
                WaitingCapsule(text: LobbyText.clientWaiting(lobby, game: session.selectedGame?.info, me: session.me.id))
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: host?.startBlockedReason)
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
        // Start stays in the lobby's column on an iPad rather than stretching edge to edge.
        .readableColumn()
        .sensoryFeedback(trigger: host?.canStart == true) { old, new in !old && new ? SensoryFeedback.selection : nil }
    }
}

/// One difficulty in a computer player's menu.
private struct SkillOption: Identifiable {
    let title: String
    let symbol: String
    let skill: BotSkill
    var id: String { title }
}

/// Under the players, for the host: the steps the others follow to get in.
private struct InviteHint: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("How friends join").textRole(.eyebrow)
            if steps.count == 1 {
                Text(steps[0])
                    .font(.ktg(.footnote))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    StepRow(number: i + 1, text: step)
                }
            }
        }
        .textCase(nil)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the lobby stands, as everyone sees it.
enum LobbyReadiness: Equatable {
    /// No game chosen yet.
    case noGame
    /// The chosen game needs `missing` more people (0: something else is in the way; the Start bar says what).
    case waiting(missing: Int)
    /// Everyone needed is here.
    case ready
    /// A round is on (a late joiner waits for the next one).
    case inProgress
}

/// The top of the lobby, as the chosen game's box lid: its box art (the "On FaceTime" badge in the corner on a
/// call), the title in printed capitals, its tagline, who's here as tokens in a punched seat tray with the empty
/// seats still needed, and a status tag that turns green with a check when the game can start. Someone who just joined sees
/// "You joined Ava" above the title, so the first thing they read is that it worked. The host also gets Change.
/// How to play is the card under it (`LobbyHowToCard`).
private struct LobbyHeroCard: View {
    let game: GameInfo?
    let isHost: Bool
    let hostName: String
    let isOnSharePlay: Bool
    let players: [PlayerInfo]
    let openSeats: Int
    let readiness: LobbyReadiness
    let onChange: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            board
            details
                .padding(AppTheme.Spacing.s)
        }
        .cardSurface()
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: game?.id)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: readiness)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: players)
        .accessibilityElement(children: .contain)
    }

    /// Under the art: the title and tagline, the seat tray and the host's Change.
    private var details: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                eyebrow
                Text(title)
                    .textRole(game == nil ? .displaySmall : .boxTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let game {
                    Text(game.tagline)
                        .textRole(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.xxs)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.s) {
                    SeatPips(players: players, openSeats: openSeats)
                    statusChip
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    SeatPips(players: players, openSeats: openSeats)
                    statusChip
                }
            }
            .padding(AppTheme.Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SeatTray.fill, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                    .strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine)
            }
            if game != nil, let onChange {
                Button("Change", systemImage: "arrow.left.arrow.right", action: onChange)
                    .buttonStyle(.capsuleSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(Text("Change game"))
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
        }
    }

    /// The lid's art, running edge to edge across the top of the card (a new game's art slides in when it
    /// changes), or an empty dashed panel while no game is chosen.
    private var board: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let game {
                    BoxArt(info: game)
                        .id(game.id)
                        .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .offset(y: -18).combined(with: .opacity),
                                                  removal: .opacity))
                } else {
                    Image(systemName: isHost ? "square.grid.2x2" : "hourglass")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .symbolEffect(.pulse, options: .repeating, isActive: !isHost && !reduceMotion)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppTheme.Surface.oat)
                        .overlay {
                            Rectangle().strokeBorder(AppTheme.Ink.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .padding(AppTheme.Spacing.s)
                        }
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if isOnSharePlay {
                SharePlayBadge()
                    .padding(AppTheme.Spacing.xs)
            }
        }
        .frame(height: 132)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.Line.ink).frame(height: AppTheme.Stroke.ink) }
        // Edge to edge across the card's top, the card's outline drawn over its rim.
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: AppTheme.Radius.card, topTrailingRadius: AppTheme.Radius.card,
                                          style: .continuous))
    }

    @ViewBuilder
    private var eyebrow: some View {
        if isHost {
            Text(game == nil ? "Your game" : "Playing").textRole(.eyebrow)
        } else {
            Label {
                Text("You joined \(hostName)").textRole(.eyebrow)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.ktg(.caption2, weight: .bold))
                    .foregroundStyle(AppTheme.Accent.sage)
            }
            .labelStyle(.titleAndIcon)
        }
    }

    private var title: String {
        if let game { return game.title }
        return isHost ? "Choose a game" : "\(hostName) is choosing a game"
    }

    private var isReady: Bool { readiness == .ready }

    private var statusChip: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: statusSymbol)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: isWaiting && !reduceMotion)
            Text(statusText)
                .contentTransition(.opacity)
        }
        .textRole(.chip)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .foregroundStyle(isReady ? AppTheme.Label.onSage : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(minHeight: 32)
        .background(isReady ? AppTheme.Accent.sage : AppTheme.Surface.card,
                    in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine)
        }
        .accessibilityElement(children: .combine)
    }

    private var isWaiting: Bool {
        if case .waiting = readiness { return true }
        return readiness == .noGame && !isHost
    }

    private var statusSymbol: String {
        switch readiness {
        case .noGame: return "square.grid.2x2"
        case .waiting: return "hourglass"
        case .ready: return "checkmark.circle.fill"
        case .inProgress: return "play.circle.fill"
        }
    }

    private var statusText: String {
        switch readiness {
        case .noGame: return isHost ? "Pick a game" : "Waiting for \(hostName)"
        case let .waiting(missing):
            if missing <= 0 { return "Not ready yet" }
            return "Waiting for \(missing) more"
        case .ready: return isHost ? "Ready to start" : "Ready to play"
        case .inProgress: return "Round in progress"
        }
    }
}

/// On a call, under the players while seats are free: how the others get in, and the share for anyone on the call
/// who doesn't have KTG yet (both phones need it).
private struct CallInviteCard: View {
    let waitingAlone: Bool

    var body: some View {
        InfoCard(systemImage: "shareplay", tint: AppTheme.Accent.sage,
                 title: waitingAlone ? "Waiting for the others on the call" : "More people can join",
                 message: "They tap Join at the top of the call, or the SharePlay prompt. Each person needs KTG on their device.") {
            InviteShareButton(title: "Send KTG to someone")
        }
    }
}

/// One player in the lobby list. Computer players show "Computer"; the host gets a difficulty menu, everyone
/// else sees the difficulty in the caption.
private struct LobbyPlayerRow: View {
    let player: PlayerInfo
    let isHost: Bool
    let isMe: Bool
    /// Dropped off and has a little while to come back: dimmed, with "Reconnecting" in the caption.
    var isAway = false
    var skill: BotSkill?
    /// Non-empty for the host looking at a computer player: shows the difficulty menu.
    var skillOptions: [SkillOption] = []
    var onSkill: (BotSkill) -> Void = { _ in }
    var onRemove: () -> Void = {}

    private var skillLabel: String? { skill.map(BotDifficulty.label(for:)) }

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            PlayerAvatarView(player: player, size: 44)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 44)
                .opacity(isAway ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: AppTheme.Spacing.xxs) {
                    Text(player.name)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                    if isHost {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.Accent.butter)
                            .frame(width: 20, height: 20)
                            .background(AppTheme.Ink.onFill, in: .circle)
                            .accessibilityLabel(Text("Host"))
                    }
                }
                if let caption {
                    Text(caption)
                        .font(.ktg(.caption, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            Spacer(minLength: 0)
            if player.isBot, !skillOptions.isEmpty {
                skillMenu
            }
            if isMe {
                Text("You")
                    .textRole(.badge)
                    .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 3)
                    .background(Color(buttonPaletteIndex: player.colorIndex), in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
            }
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
        .selectionOutline(isMe ? Color(buttonPaletteIndex: player.colorIndex) : nil, radius: AppTheme.Radius.tile)
        .accessibilityElement(children: skillOptions.isEmpty ? .combine : .contain)
    }

    /// "Host", "Computer · Hard", "Computer" (the host has the difficulty menu instead), with the colour name.
    private var caption: String? {
        var parts: [String] = []
        if isAway { parts.append("Reconnecting") }
        if player.isBot {
            parts.append(skillOptions.isEmpty ? (skillLabel.map { "Computer \u{00B7} \($0)" } ?? "Computer") : "Computer")
        } else if isHost {
            parts.append("Host")
        }
        parts.append(PlayerTint.name(forIndex: player.colorIndex))
        return parts.joined(separator: " \u{00B7} ")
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
                    .font(.ktg(.caption, weight: .bold))
                    .imageScale(.small)
            }
            .textRole(.chip)
            .foregroundStyle(AppTheme.Ink.primary)
            .lineLimit(1)
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: 36)
            .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
            // 36 pt capsule, 44 pt hit area.
            .padding(.vertical, AppTheme.Spacing.xxs)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.pressable)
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
                let problem = game.info.playerCountProblem(playerCount)
                let selected = game.id == selectedID
                Button {
                    onSelect(game.id)
                    dismiss()
                } label: {
                    HStack(spacing: AppTheme.Spacing.s) {
                        SaucerTile(systemImage: game.info.symbol, tint: AppTheme.color(for: game.info), size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(game.info.title)
                                .textRole(.cardTitle)
                                .foregroundStyle(AppTheme.Ink.primary)
                            Label {
                                Text(problem ?? game.info.playersText)
                            } icon: {
                                Image(systemName: problem == nil ? "person.2.fill" : "person.badge.clock")
                            }
                            .font(.ktg(.subheadline))
                            .foregroundStyle(problem == nil ? AppTheme.Ink.secondary : AppTheme.Accent.boxRed)
                        }
                        Spacer(minLength: 0)
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.ktg(.title2))
                                .foregroundStyle(AppTheme.Accent.boxRed)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(AppTheme.Spacing.s)
                    .cardSurface(radius: AppTheme.Radius.tile, raised: selected, elevation: nil)
                    .selectionOutline(selected ? AppTheme.Accent.boxRed : nil, radius: AppTheme.Radius.tile)
                    .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .shellListRow()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // A readable column when the sheet is wide (an iPad); no change on a phone.
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            .background { AppBackground() }
            .navigationTitle("Pick a game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .shellSheetSizing([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
#endif
