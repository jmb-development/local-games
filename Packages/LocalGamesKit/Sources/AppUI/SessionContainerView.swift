#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// The full-screen session: switches on `session.phase` — lobby, starting, playing, game over, disconnected —
/// and layers toasts and game haptics over every phase.
struct SessionContainerView: View {
    let model: AppModel
    /// What was presented. The session on screen can be swapped for another one under the same id
    /// (`AppModel.swapSession`), which `active` follows whether or not the presentation passes it on.
    private let presented: ActiveSession
    private var active: ActiveSession {
        guard let current = model.activeSession, current.id == presented.id else { return presented }
        return current
    }
    @Environment(\.scenePhase) private var scenePhase
    /// The running game has its orientation and has settled (set by `GameContainerView`); until then the curtain
    /// covers it. Kept per running game: when this phone's session is swapped mid-match (`HostTakeover`), or the
    /// match is joined again, the new game settles under the curtain too.
    @State private var revealedGame: RevealedGame?
    /// A leave or end of match is waiting for the window to turn back to portrait under the curtain.
    @State private var returningToPortrait = false
    /// The session opened straight into a match (vs Computer, solo): Home's curtain was already showing the card,
    /// so this one appears without its entrance and without avatars, exactly like it.
    @State private var openedInMatch: Bool
    /// This match's first-time hints (`GameHints`), made as each match starts: active only when this phone had
    /// not played the game before.
    @State private var hints: GameHints?
    @State private var firstMatchOfGame = false
    /// A hint is in the game's toast slot now: the game steps its banners there aside, as for a toast.
    @State private var hintInToastSlot = false

    init(model: AppModel, active: ActiveSession) {
        self.model = model
        presented = active
        _openedInMatch = State(initialValue: active.session.phase.kind == .playing)
    }

    private var session: any PlaySession { active.session }

    private struct RevealedGame: Equatable {
        let gameID: String
        let runtime: ObjectIdentifier
    }

    private var gameRevealed: Bool {
        guard let revealedGame, let runtime = session.phase.runtime else { return false }
        return revealedGame.runtime == ObjectIdentifier(runtime)
    }

    /// The host's name as players know it: the lobby's host first, else the name its phone advertised.
    private var hostName: String? {
        if isFollowing { return nil }
        return session.lobby.host?.name ?? active.client?.hostPeer?.displayName
    }

    /// What the game does while this phone is away: a real-time one waits, a turn-based one waits on my turn.
    private var reconnectingMatch: ReconnectingCopy.Match {
        guard session.phase.kind == .playing, let game = session.phase.game else { return .none }
        return game.info.tickRate != nil ? .realtime : .turnBased
    }

    /// This phone hosted until another one took over, and is on its way there: the lobby it has still names itself.
    private var isFollowing: Bool { active.client != nil && session.lobby.hostID == session.me.id }

    /// Who hosts if the host stays away (`LobbyState.standIn`).
    private var takeover: ReconnectingCopy.StandIn? {
        guard !isFollowing, let standIn = session.lobby.standIn else { return nil }
        return standIn.id == session.me.id ? .me : .other(standIn.name)
    }

    var body: some View {
        NavigationStack {
            content
                .environment(\.sessionToastShowing, !session.toasts.isEmpty || hintInToastSlot)
                .environment(\.gameHints, hints)
                .environment(\.firstMatchOfGame, firstMatchOfGame)
                // First-time hints: in the game's hint slot, else its toast slot, else at the top. They wait while a
                // toast is up, while the curtain covers the game, and while the game's own line has the place.
                .overlayPreferenceValue(GameHintPlacesKey.self) { places in
                    if let hints, hints.lesson != nil, session.phase.kind == .playing {
                        // A Learn lesson: the coach card instead of hints, in the same place.
                        GeometryReader { proxy in
                            LessonCoachOverlay(hints: hints, place: hintPlace(places, in: proxy),
                                               blocked: curtainReason != nil || places.coachHidden || places.slot?.busy == true,
                                               onLeave: leaveGame)
                        }
                    } else if let hints, session.phase.kind == .playing {
                        GeometryReader { proxy in
                            let place = hintPlace(places, in: proxy)
                            GameHintOverlay(hints: hints, place: place,
                                            blocked: !session.toasts.isEmpty || curtainReason != nil
                                                || places.slot?.busy == true
                                                || (places.slot == nil && places.toast?.holding == true),
                                            inToastSlot: $hintInToastSlot)
                        }
                    }
                }
                // A game that declares a top banner slot (`sessionToastSlot()`) gets its toasts there, one at a
                // time; otherwise they stack at the top of the screen.
                .overlayPreferenceValue(ToastSlotPreferenceKey.self, alignment: .top) { slot in
                    GeometryReader { proxy in
                        ToastOverlay(session: session, players: model.rosterForStandings(lobby: session.lobby.players),
                                     slot: slot.map { proxy[$0.bounds] }, slotHeld: slot?.holding ?? false)
                    }
                }
                .overlay {
                    if let client = active.client, client.isReconnecting {
                        ReconnectingOverlay(title: ReconnectingCopy.title(sessionName: session.lobby.sessionName,
                                                                          hostName: hostName),
                                            message: ReconnectingCopy.message(hostName: hostName,
                                                                              isOnSharePlay: model.isOnSharePlay,
                                                                              match: reconnectingMatch,
                                                                              standIn: takeover)) {
                            leaveGame()
                        }
                        .transition(.opacity)
                    }
                }
        }
        // Over the navigation bar too, so not even the game's toolbar is seen before the window has turned.
        .overlay {
            if let reason = curtainReason {
                GameCurtainCard(game: session.phase.game ?? session.selectedGame, reason: reason,
                                players: openedInMatch ? [] : session.lobby.players,
                                animatesEntrance: !openedInMatch)
                    .transition(.opacity)
            }
        }
        .onChange(of: session.phase.kind) { old, new in
            // A match ended (results, or the host ended the round): turn back to portrait under the curtain.
            if old == .playing && new != .playing { returnToPortrait(then: nil) }
        }
        // Home's curtain (`AppModel.launchingGame`) is hidden under this screen now; drop it once the cover is
        // surely on screen, so Home is plain again when the session closes.
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            model.launchingGame = nil
        }
        // Normally already portrait (the curtain turned it); a safety net for a session closed from elsewhere.
        .onDisappear { OrientationController.shared.apply(.portrait) }
        .sessionHaptics(session)
        // Every phone feels the game begin, not just the host's.
        .sensoryFeedback(trigger: session.phase.kind == .playing) { old, new in
            !old && new ? SensoryFeedback.start : nil
        }
        .onChange(of: session.lobby.players, initial: true) { _, players in model.remember(players) }
        // iOS suspends a backgrounded app and the radio drops: the host stops the match's clocks and seat holds
        // until it is back, then advertises again; a client stops counting the wait for a missing host.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                active.host?.enterBackground()
                active.client?.enterBackground()
            case .active:
                active.host?.returnToForeground()
                active.client?.returnToForeground()
            default:
                break
            }
        }
        .onChange(of: session.phase) { _, phase in
            if let runtime = phase.runtime { model.remember(runtime.players) }
        }
        // Played once (vs Computer and solo open straight into the match, hence `initial`): the lobby's how-to
        // card starts closed for this game from now on.
        //
        // First-time hints read whether it was played before here, before it is recorded.
        .onChange(of: session.phase.kind, initial: true) { _, kind in
            guard kind == .playing, let game = session.phase.game else {
                hintInToastSlot = false
                return
            }
            let firstMatch = !model.hasPlayed(gameID: game.id)
            firstMatchOfGame = firstMatch
            if let host = active.host, host.isLesson {
                hints = GameHints(lesson: LessonCatalog.steps(for: game.id))
            } else {
                hints = GameHints(gameID: game.id, firstMatch: firstMatch)
            }
            model.markPlayed(gameID: game.id)
        }
        // Learn: the computer players join in at the lesson's step for it, and once it is over the session is an
        // ordinary game against them (a rematch has no lesson).
        .onChange(of: LessonProgress(hints?.lesson), initial: true) { _, progress in
            guard let host = active.host, host.isLesson || host.botsHeld, let progress else { return }
            if progress.computersPlay { host.botsHeld = false }
            if progress.finished { host.isLesson = false }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: session.phase.kind)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isJoining)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion),
                   value: active.client?.isReconnecting)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether the curtain is up, and why (`GameCurtain`).
    private var curtainReason: GameCurtain.Reason? {
        GameCurtain.reason(phase: session.phase.kind, gameRevealed: gameRevealed,
                           returningToPortrait: returningToPortrait,
                           landscapeApplied: DeviceKind.current == .phone
                               && OrientationController.shared.current.isLandscape)
    }

    /// Where the hint goes, in `proxy`'s coordinates (`GameHintOverlay.Place`).
    private func hintPlace(_ places: GameHintPlacesKey.Places, in proxy: GeometryProxy) -> GameHintOverlay.Place {
        if let slot = places.slot { return .slot(proxy[slot.bounds], slot.placement) }
        if let toast = places.toast { return .toastSlot(proxy[toast.bounds]) }
        return .top
    }

    /// Leave, End for everyone, or Leave on the reconnecting card. From a landscape match the curtain comes up and
    /// the window turns to portrait first, so the session then slides away in portrait over a portrait Home.
    private func leaveGame() {
        returnToPortrait { [model] in model.leaveSession() }
    }

    /// Leave, letting the stand-in host the game from here.
    private func leaveToStandIn() {
        returnToPortrait { [model] in model.leaveToStandIn() }
    }

    /// Brings the curtain up over a landscape match, turns the window to portrait under it, then either runs
    /// `finish` (leaving: the session slides away with the curtain) or lifts the curtain off the portrait screen
    /// now showing (results, lobby). Straight to `finish` when the window is not landscape.
    private func returnToPortrait(then finish: (() -> Void)?) {
        let controller = OrientationController.shared
        guard DeviceKind.current == .phone, controller.current.isLandscape else {
            controller.apply(.portrait)
            finish?()
            return
        }
        guard !returningToPortrait else { return }   // already on its way (a second tap on Leave)
        let fade = AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion)
        OrientationLog.note("curtain up, leaving landscape")
        withAnimation(fade) { returningToPortrait = true }
        let session = self.session
        Task { @MainActor in
            try? await Task.sleep(for: GameCurtain.coverDelay)
            // A new match started meanwhile and asked for its own orientation: leave that be.
            if finish != nil || session.phase.kind != .playing {
                controller.apply(.portrait)
            }
            let deadline = ContinuousClock.now + GameCurtain.portraitTimeout
            while !DeviceKind.interfaceIsPortrait && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(30))
            }
            OrientationLog.note("window portrait: \(DeviceKind.interfaceIsPortrait)")
            try? await Task.sleep(for: GameCurtain.rotationSettle)
            if let finish {
                finish()
            } else {
                OrientationLog.note("curtain down")
                withAnimation(fade) { returningToPortrait = false }
            }
        }
    }

    /// A client whose radio connected but whom the host hasn't welcomed yet.
    private var isJoining: Bool {
        guard case .lobby = session.phase, let client = active.client else { return false }
        return !client.hasJoined
    }

    /// Shell screens rise 12 pt into place as they fade in and simply fade out (Motion: entrances); a running game
    /// only cross-fades, so a 3D scene never slides. Reduce Motion: fades only.
    private var screenTransition: AnyTransition {
        reduceMotion ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(y: AppTheme.Motion.entranceRise)), removal: .opacity)
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .lobby:
            if isJoining {
                JoiningView(hostName: hostName, isOnSharePlay: model.isOnSharePlay) { model.leaveSession() }
                    .transition(.opacity)
            } else {
                LobbyView(model: model, session: session)
                    .id(ObjectIdentifier(session))   // a new one when this phone starts or stops hosting
                    .transition(screenTransition)
            }
        case .starting:
            // The curtain (`curtainReason`) shows "Starting …" over this and stays up into the match.
            AppBackground()
                .transition(.opacity)
        case let .playing(game, runtime):
            GameContainerView(model: model, session: session, game: game, runtime: runtime,
                              revealed: Binding(get: { gameRevealed }, set: { shown in
                                  revealedGame = shown ? RevealedGame(gameID: game.id, runtime: ObjectIdentifier(runtime))
                                      : nil
                              }),
                              leave: leaveGame, leaveToStandIn: leaveToStandIn,
                              staysLandscape: revealedGame?.gameID == game.id
                                  && OrientationController.shared.current.isLandscape)
                // The game's view keeps its runtime from when it appeared, so a new runtime gets a new view.
                .id(ObjectIdentifier(runtime))
                .transition(.opacity)
        case let .gameOver(game, result):
            GameOverView(model: model, session: session, game: game, result: result)
                .transition(screenTransition)
        case .disconnected:
            DisconnectedView(ending: SessionEnding(reason: active.client?.endReason, message: session.connectionError,
                                                   hostName: hostName, isOnSharePlay: model.isOnSharePlay)) {
                model.closeSession()
            }
            .transition(screenTransition)
        }
    }
}

/// Waiting for the host's welcome after the link connected: what a friend sees between tapping Join (in FaceTime or
/// in the list) and the lobby. On a call it says so with the SharePlay symbol instead of the nearby radar, and
/// promises the next step in plain words.
private struct JoiningView: View {
    let hostName: String?
    let isOnSharePlay: Bool
    let onCancel: () -> Void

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
        VStack(spacing: AppTheme.Spacing.l) {
            RadarView(systemImage: isOnSharePlay ? "shareplay" : "antenna.radiowaves.left.and.right",
                      tint: isOnSharePlay ? AppTheme.Accent.sage : AppTheme.Accent.boxRed)
            VStack(spacing: AppTheme.Spacing.xs) {
                if isOnSharePlay {
                    Text("On your call").textRole(.eyebrow)
                }
                Text(title)
                    .textRole(.display)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(isOnSharePlay ? "The lobby opens in a moment. Stay on the call."
                                   : "The lobby opens as soon as you're in.")
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Cancel", action: onCancel)
                .buttonStyle(.capsuleSecondary)
        }
        .padding(AppTheme.Spacing.xl)
        // On an iPad the lines wrap in a readable centred column. No change on a phone.
        .readableColumn()
        .setDownEntrance()
    }

    private var title: String {
        guard let hostName else { return "Joining\u{2026}" }
        return "Joining \(hostName)\u{2026}"
    }
}

/// The link to the host dropped (this phone locked or was carried off, or the host's did); the session is finding
/// it again for up to `ClientSession.reconnectGrace` (90 s). Covers the game so taps don't go nowhere. The words
/// come from `ReconnectingCopy`.
private struct ReconnectingOverlay: View {
    let title: String
    let message: String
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
                .foregroundStyle(AppTheme.Accent.boxRed)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .frame(width: 64, height: 64)
                .background(AppTheme.Surface.oat, in: .circle)
            Text(title)
                .font(.ktg(.title2, weight: .bold))
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textRole(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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

/// The game curtain (`GameCurtain`): the game's box art and the "Starting …" line, with everyone's
/// avatar set down in a row in a lobby match ("we're all sitting down to play"). It covers the screen between the
/// host's "start" and the game, and while the window turns to or from a landscape game, so the only thing seen
/// turning is this card. Centred and orientation-neutral; fits a 375 pt landscape height.
struct GameCurtainCard: View {
    let game: AnyGame?
    var reason: GameCurtain.Reason = .starting
    /// Everyone sitting down; with one or none, a spinner while starting.
    var players: [PlayerInfo] = []
    /// The set-down entrance. Off when this card replaces an identical one (Home's curtain under the setup sheet),
    /// so the swap is invisible. Must not change while the card is on screen.
    var animatesEntrance = true

    var body: some View {
        VStack(spacing: AppTheme.Spacing.l) {
            Group {
                if let game {
                    BoxArt(info: game.info)
                } else {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppTheme.Surface.card)
                }
            }
            .frame(width: 220, height: 148)
            .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
            .setDownEntrance(isEnabled: animatesEntrance)
            Text(title)
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .setDownEntrance(index: 1, isEnabled: animatesEntrance)
            if reason == .starting {
                if players.count > 1 {
                    // Up to eight 40 pt avatars; a tighter overlap keeps eight inside a 375 pt screen.
                    HStack(spacing: players.count > 5 ? -6 : AppTheme.Spacing.xs) {
                        ForEach(Array(players.enumerated()), id: \.element.id) { index, player in
                            PlayerAvatarView(player: player, size: 40)
                                .playerMark(colorIndex: player.colorIndex, avatarSize: 40)
                                .padding(2)
                                .background(AppTheme.Surface.base, in: .circle)
                                .setDownEntrance(index: index + 2, isEnabled: animatesEntrance)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(players.count) players"))
                } else {
                    ProgressView()
                        .tint(AppTheme.Ink.secondary)
                }
            }
        }
        .padding(AppTheme.Spacing.xl)
        // A long game title wraps in a readable centred column on an iPad. No change on a phone.
        .readableColumn()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AppBackground() }
        .contentShape(.rect)   // opaque to touches too: nothing under it is tappable while it is up
    }

    private var title: String {
        switch reason {
        case .starting: return "Starting \(game?.info.title ?? "the game")\u{2026}"
        case .leaving: return game?.info.title ?? ""
        }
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
            self.init(title: "\(host) ended the game", symbol: "house.fill", subtitle: "Thanks for playing.")
        case .removed:
            self.init(title: "You were removed from the game", symbol: "person.fill.xmark",
                      subtitle: "You can still play something else from home.")
        case .lostConnection:
            self.init(title: "Lost connection to \(host)", symbol: "wifi.exclamationmark",
                      subtitle: isOnSharePlay
                        ? "Make sure you both stay on the call, then join again."
                        : "Stay close with Wi-Fi on and join again. If you can't find the game, it has ended.")
        case .hostLeft:
            self.init(title: "\(host) left the game", symbol: "door.left.hand.open",
                      subtitle: "The game can't go on without them. You can start a new one from home.")
        case .versionMismatch:
            self.init(title: "Update needed", symbol: "arrow.down.app",
                      subtitle: "You and \(host) have different versions of KTG. Update both devices, then join again.")
        case .full:
            self.init(title: "This game is full", symbol: "person.3.fill",
                      subtitle: "Ask \(host) to make room, then join again.")
        case let .other(text):
            self.init(title: text, symbol: "exclamationmark.circle", subtitle: "Go back home to try again.")
        case nil:
            self.init(title: "Thanks for playing", symbol: "house.fill", subtitle: nil)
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
                        .font(.ktg(.body))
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
        // On an iPad the lines wrap in a readable centred column. No change on a phone.
        .readableColumn()
    }
}
#endif

/// What the session container watches of a lesson.
private struct LessonProgress: Equatable {
    var computersPlay: Bool
    var finished: Bool

    init?(_ lesson: LessonSequence?) {
        guard let lesson else { return nil }
        computersPlay = lesson.computersPlay
        finished = lesson.isFinished
    }
}
