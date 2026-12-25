#if os(iOS)
import SwiftUI
import UIKit
import GameCore
import Networking

/// A running match: the game's own view (`game.makeView(for:)`) filling the screen under a native glass
/// toolbar with the game's symbol and title, "How to play", host round controls, and Leave with confirmation.
/// When the game declares `.gameOrientation(.landscape)` the window rotates, the toolbar is replaced by a small
/// floating control capsule (top-leading) and the status bar hides; portrait comes back when the match ends.
/// Toasts (including rejected moves) and haptics are layered on by `SessionContainerView`.
struct GameContainerView: View {
    let model: AppModel
    let session: any PlaySession
    let game: AnyGame
    let runtime: any ClientGameRuntime
    /// Set once the game has its orientation and the window has finished turning: the session's curtain
    /// (`GameCurtain`) covers the game until then, so no frame of it is seen in the wrong shape.
    @Binding var revealed: Bool
    /// Leave / End for everyone (the session turns the window back to portrait under the curtain first).
    let leave: () -> Void
    /// Leave, and let the stand-in host (`AppModel.leaveToStandIn`), turning the window back the same way.
    let leaveToStandIn: () -> Void
    /// This game was already on screen in landscape: another phone's session took over from the one that showed it
    /// (`HostTakeover`). The window stays as it is until the game's own declaration arrives.
    var staysLandscape = false
    /// The window had to turn for this game, so the reveal waits for iOS's rotation to finish.
    @State private var awaitedRotation = false
    @State private var showingRules = false
    @State private var confirmingLeave = false
    @State private var confirmingEndRound = false
    /// The host chose "End the game" for a match too few players would be left in.
    @State private var confirmingEndForAway = false
    /// What the game view declares with `.gameOrientation(_:)`; `nil` = portrait.
    @State private var declaredOrientation: GameOrientation?
    /// True when the screen is wider than tall (what iOS actually shows).
    @State private var isWide = false
    /// Shown when iOS has not rotated to the requested orientation after a moment (iPhone).
    @State private var showingRotateHint = false
    /// iPad: the game space as if the keyboard were down (`keyboardFreeArea`).
    @State private var keyboardFreeSize: CGSize = .zero
    /// The game's extra items for the "..." menu (`gameMenuItems`).
    @State private var menuItems: [GameMenuItem] = []
    private let device = DeviceKind.current
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// This match's first-time hints: "Show hints again" in How to play restarts them.
    @Environment(\.gameHints) private var hints

    private var host: HostSession? { session as? HostSession }
    private var isSolo: Bool { session.isOffline }
    private var orientation: GameOrientation {
        GameOrientation.resolved(declared: declaredOrientation ?? (staysLandscape ? .landscape : nil), isPlaying: true)
    }
    private var isLandscape: Bool { orientation.isLandscape }
    /// iPhone only: the window has not rotated to the game's orientation yet. An iPad is never rotated for the
    /// player, so it letterboxes instead (`gameFrame`).
    /// The keyboard, for a landscape game: none of them takes typing, so a keyboard inset left over from the
    /// screen before (the profile's name field; the iPad's floating keyboard or shortcut bar can leave one behind)
    /// must not lift its bottom controls. The owner's iPad shots had Racing's steering and Spoon Ball's Swing about
    /// 300 pt up the screen. Portrait games keep avoiding the keyboard: Sketch and Who Said It type during play.
    private var landscapeKeyboardRegions: SafeAreaRegions { isLandscape ? .keyboard : [] }
    private var orientationMismatch: Bool { device == .phone && isLandscape != isWide }

    var body: some View {
        Group {
            if device == .pad {
                // iPad: the game sizes itself to this space in the same pass (`.gameOrientation` reads
                // `gameArea`), measured outside the away pill so a portrait column never changes width when
                // someone drops or comes back.
                GeometryReader { proxy in gameLayer(area: keyboardFreeArea(proxy.size)) }
                    .ignoresSafeArea(landscapeKeyboardRegions)
                    .background {
                        Color.clear
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { keyboardFreeSize = $0 }
                            .ignoresSafeArea(.keyboard)
                    }
            } else {
                gameLayer(area: nil)
                    .ignoresSafeArea(landscapeKeyboardRegions)
            }
        }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > proxy.size.height
            } action: { wide in
                isWide = wide
            }
            // Nothing from the screens before keeps the keyboard up into the game.
            .onAppear { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil,
                                                        for: nil) }
            .onChange(of: orientation, initial: true) { _, wanted in
                OrientationLog.note("game \(game.id) wants \(wanted.rawValue)")
                OrientationController.shared.apply(wanted)
            }
            // (Leaving turns back to portrait in `SessionContainerView`, under the curtain, not here: doing it as
            // this view goes would turn the window while the game is still fading out.)
            //
            // The curtain lifts once the window matches the game: after a short beat for the game's declaration to
            // arrive, or after iOS's turn has finished. iOS normally rotates at once; if it still hasn't after a
            // moment, the game shows anyway and asks the player to turn the phone.
            .task(id: orientationMismatch) {
                guard orientationMismatch else {
                    showingRotateHint = false
                    guard !revealed else { return }
                    try? await Task.sleep(for: GameCurtain.revealDelay(afterRotation: awaitedRotation))
                    if !Task.isCancelled && !orientationMismatch { reveal() }
                    return
                }
                if !revealed { awaitedRotation = true }
                // A request made while the session was still being presented can be dropped: ask once more.
                try? await Task.sleep(for: GameCurtain.rotationRetry)
                guard !Task.isCancelled, orientationMismatch else { return }
                OrientationController.shared.retry()
                try? await Task.sleep(for: GameCurtain.rotationTimeout - GameCurtain.rotationRetry)
                if !Task.isCancelled && orientationMismatch {
                    OrientationLog.note("iOS did not turn to \(orientation.rawValue); showing the hint")
                    showingRotateHint = true
                    reveal()
                }
            }
            .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
            .statusBarHidden(isLandscape)
            .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: awayText)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: pausedNames)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isLandscape)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: showingRotateHint)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ChromeLeaveToolbarItem(title: leaveTitle, isPresented: leaveBinding(landscape: false)) {
                    leaveActions
                } message: {
                    Text(leaveMessage)
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: game.info.symbol)
                            .symbolRenderingMode(.hierarchical)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.color(for: game.info))
                        Text(game.info.title)
                            .textRole(.cardTitle)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showingRules = true } label: { ChromeCircleLabel(systemImage: "questionmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("How to play")
                }
                .sharedBackgroundVisibility(.hidden)
                if host != nil && !isSolo {
                    ToolbarItem(placement: .primaryAction) {
                        ChromeMenuCircle(systemImage: "ellipsis") {
                            Button("End this round", systemImage: "arrow.uturn.backward") {
                                confirmingEndRound = true
                            }
                        }
                        .accessibilityLabel("Round options")
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
            .sheet(isPresented: $showingRules) {
                RulesSheet(info: game.info, onShowHints: hints?.hasHints == true ? { [hints] in hints?.restart() } : nil)
            }
            .confirmationDialog("End this round?", isPresented: $confirmingEndRound, titleVisibility: .visible) {
                Button("End round", role: .destructive) { host?.returnToLobby() }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text("Everyone goes back to pick a game. Nobody wins this round.")
            }
            .confirmationDialog(AwayCopy.endGameTitle, isPresented: $confirmingEndForAway, titleVisibility: .visible) {
                Button("End the game", role: .destructive) { host?.continueWithoutAwayPlayers() }
                Button("Keep waiting", role: .cancel) {}
            } message: {
                Text(endForAwayMessage)
            }
    }

    /// iPad: the game's space with the keyboard ignored, so a portrait column keeps its width while typing (the
    /// game still only gets the height above the keyboard: `.gameOrientation` caps, never stretches). A height
    /// measured for another width (the iPad just turned) is not used, so a turn never lays out the wrong shape.
    private func keyboardFreeArea(_ size: CGSize) -> CGSize {
        guard abs(keyboardFreeSize.width - size.width) < 1 else { return size }
        return CGSize(width: size.width, height: max(size.height, keyboardFreeSize.height))
    }

    /// The game with its overlays. `area` is the iPad's game space (`nil` on a phone, where the window rotates to
    /// the game and the game gets all of it).
    @ViewBuilder private func gameLayer(area: CGSize?) -> some View {
        let width = Double(area?.width ?? 0)
        let height = Double(area?.height ?? 0)
        game.makeView(for: runtime)
            .environment(\.gameOrientation, orientation)
            .environment(\.gameArea, area)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onPreferenceChange(GameOrientationPreferenceKey.self) { value in declaredOrientation = value }
            .onPreferenceChange(GameMenuItemsPreferenceKey.self) { value in menuItems = value }
            .background { AppBackground(subtle: true) }
            // A real-time match waiting for someone: a card over the game (the chrome stays usable on top).
            .overlay {
                if let names = pausedNames {
                    PausedForAwayCard(names: names, keepPlaying: keepPlaying)
                        .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !isLandscape, let text = awayText {
                    AwayPill(text: text, keepPlaying: keepPlaying)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .readableColumn(maxWidth: ScreenLayout.sheetWidth)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // Landscape: no navigation bar; Leave and the menu float in a glass capsule in the top-leading corner
            // (`GameChrome.landscapeCorner`) and the away pill floats top-centre, so the game gets the full screen.
            // (A game letterboxed at the bottom of an upright iPad leaves them in the band above it.)
            .overlay(alignment: .topLeading) {
                if isLandscape {
                    LandscapeControls(onRules: { showingRules = true },
                                      onEndRound: host != nil && !isSolo ? { confirmingEndRound = true } : nil,
                                      phoneSettings: game.phoneSettings(lobby: session.lobby.settings(for: game)),
                                      menuItems: menuItems) {
                        ChromeLeaveButton(title: leaveTitle, isPresented: leaveBinding(landscape: true)) {
                            leaveActions
                        } message: {
                            Text(leaveMessage)
                        }
                    }
                        .padding(.leading, GameChrome.cornerInset)
                        .padding(.top, GameChrome.cornerInset)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if isLandscape, let text = awayText {
                    AwayPill(text: text, keepPlaying: keepPlaying)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .padding(.top, AppTheme.Spacing.xs)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // iPhone: iOS has not rotated after a moment.
            .overlay(alignment: .bottom) {
                if showingRotateHint {
                    RotateHint(orientation: orientation, device: device)
                        .padding(.bottom, AppTheme.Spacing.xl)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            // iPad held upright with a landscape game letterboxed at the bottom: the pill in the band above it.
            .overlay(alignment: .top) {
                if area != nil, ScreenLayout.showsTurnHint(for: orientation, width: width, height: height,
                                                           device: device,
                                                           interfaceIsPortrait: DeviceKind.interfaceIsPortrait) {
                    RotateHint(orientation: orientation, device: device)
                        .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.m)
                        .allowsHitTesting(false)
                }
            }
            // iPad: a frame too small to play in (a landscape game in a narrow Split View column).
            .overlay {
                if ScreenLayout.isTooSmallToPlay(for: orientation, width: width, height: height, device: device) {
                    WindowTooSmallCard()
                }
            }
    }

    /// The Leave confirmation hangs off whichever X is on screen (the toolbar's in portrait, the corner's in
    /// landscape), so only that one presents it and its popover points at the X.
    private func leaveBinding(landscape: Bool) -> Binding<Bool> {
        Binding(get: { confirmingLeave && isLandscape == landscape }, set: { confirmingLeave = $0 })
    }

    /// Lifts the session's curtain off the game (a fade).
    private func reveal() {
        guard !revealed else { return }
        OrientationLog.note("game \(game.id) revealed (\(isWide ? "wide" : "tall"), after rotation: \(awaitedRotation))")
        withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion)) { revealed = true }
    }

    @ViewBuilder private var leaveActions: some View {
        if let standIn = model.standIn {
            Button(LeaveCopy.leaveButton(standIn: standIn.name)) { leaveToStandIn() }
        }
        Button(host != nil && !isSolo ? LeaveCopy.endForEveryone : "Leave", role: .destructive) { leave() }
        Button("Keep playing", role: .cancel) {}
    }

    private var leaveTitle: String {
        if isSolo { return "Stop playing?" }
        return host != nil && model.standIn == nil ? "End the game for everyone?" : LeaveCopy.title
    }

    /// Who the table waits for, except this phone's player.
    private var awayNames: [String] {
        session.lobby.awayPlayers.filter { $0.id != session.me.id }.map(\.name)
    }

    /// "Waiting for Dad to reconnect…" while someone's seat is held in a turn-based match (play goes on); `nil`
    /// when nobody is away or the match is paused (the card says it then).
    private var awayText: String? {
        let names = awayNames
        guard !names.isEmpty, !session.lobby.isMatchPaused else { return nil }
        return "Waiting for \(AwayCopy.list(names)) to reconnect\u{2026}"
    }

    /// "Dad and Ava" while a real-time match is paused for them, or the host's name when it is paused because the
    /// host's app went to the background; `nil` otherwise.
    private var pausedNames: String? {
        guard session.lobby.isMatchPaused else { return nil }
        let names = awayNames
        if !names.isEmpty { return AwayCopy.list(names) }
        guard host == nil, let hostName = session.lobby.host?.name else { return nil }
        return hostName
    }

    /// The host's "Keep playing without them", or "End the game" (with a confirmation) when too few players would
    /// be left; `nil` on other phones.
    private var keepPlaying: KeepPlayingButton? {
        guard let host else { return nil }
        let endsGame = host.continueWithoutAwayOutcome?.endsGame == true
        return KeepPlayingButton(title: AwayCopy.keepPlayingTitle(endsGame: endsGame), endsGame: endsGame) {
            if host.continueWithoutAwayOutcome?.endsGame == true {
                confirmingEndForAway = true
            } else {
                host.continueWithoutAwayPlayers()
            }
        }
    }

    /// "Ben isn't back, and there aren't enough players to go on. You win."
    private var endForAwayMessage: String {
        let winners = host?.continueWithoutAwayOutcome?.winners ?? []
        let names = winners.map { $0 == session.me.id ? "You" : (session.lobby.player($0)?.name ?? $0.rawValue) }
        return AwayCopy.endGameMessage(away: awayNames, winners: names)
    }

    private var leaveMessage: String {
        if model.isMidComputerMatch { return "Leaving now counts as a loss against the computer." }
        if isSolo { return "This game won't be saved." }
        if let standIn = model.standIn {
            return LeaveCopy.message(standIn: standIn.name, isPlaying: true, playersLeft: runtime.players.count - 1)
        }
        if host != nil { return "You're the host, so the game ends for everyone." }
        // A match needs two players, so leaving a two-player game ends it for the one left behind.
        if session.lobby.players.count <= 2 { return "This ends the game for the other player." }
        return "The others can keep playing without you."
    }
}

/// The game container's controls in landscape: Leave, and a menu with How to play, (host) End this round and the
/// game's choices for this phone (`PhoneSetting`, such as Spoon Ball's "How I pitch", each a submenu picker that
/// changes it mid-match), as two quiet 32 pt chrome circles (`ChromeCircleLabel`), each in a 44 pt hit target. Fits
/// inside `GameChrome.landscapeCorner`; the same circles as the portrait toolbar.
private struct LandscapeControls<Leave: View>: View {
    let onRules: () -> Void
    let onEndRound: (() -> Void)?
    /// The selected game's choices for this phone (none for most games).
    let phoneSettings: [PhoneSetting]
    /// The game's own extra buttons (`gameMenuItems`).
    var menuItems: [GameMenuItem] = []
    /// The Leave circle, with its confirmation attached (`ChromeLeaveButton`).
    @ViewBuilder let leave: () -> Leave

    var body: some View {
        // Small merge distance: the circles sit 12 pt apart and should stay two separate circles, not blend.
        GlassEffectContainer(spacing: AppTheme.Spacing.xxs) {
            HStack(spacing: 0) {
                leave()
                // Same 32 pt circle as Leave: the glass sits behind the menu (see `ChromeMenuCircle`).
                // The game's own buttons first (only test builds have any: Spoon Ball's "Felt weird"), right under
                // the circle, so a mark is one short reach and the menu is open the least time over the game.
                ChromeMenuCircle(systemImage: "ellipsis") {
                    ForEach(menuItems) { item in
                        Button(item.title, systemImage: item.systemImage) { item.action() }
                    }
                    if !menuItems.isEmpty { Divider() }
                    Button("How to play", systemImage: "questionmark.circle", action: onRules)
                    if let onEndRound {
                        Button("End this round", systemImage: "arrow.uturn.backward", action: onEndRound)
                    }
                    ForEach(phoneSettings) { setting in
                        PhoneSettingMenuPicker(setting: setting)
                    }
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Game options")
            }
            .buttonStyle(.plain)
        }
    }
}

/// The host's button on the away pill and the paused card.
private struct KeepPlayingButton {
    /// "Keep playing without them" or "End the game".
    let title: String
    /// True when pressing it ends the match (it asks first).
    let endsGame: Bool
    let action: () -> Void
}

/// A glass pill under the toolbar (top-centre in landscape) while a turn-based table waits for someone to come
/// back. Play goes on meanwhile; the host also gets "Keep playing without them" ("End the game" when too few would
/// be left), for when it is that player's turn.
private struct AwayPill: View {
    let text: String
    let keepPlaying: KeepPlayingButton?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Text over the button, both free to wrap, so nothing truncates at 375 pt portrait or with large text.
        // On a rounded panel when there is a button; the plain status stays a capsule.
        VStack(spacing: AppTheme.Spacing.xs) {
            Label {
                Text(text)
                    .id(text)
                    .transition(.opacity)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(AppTheme.Accent.boxRed)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            }
            .accessibilityElement(children: .combine)
            if let keepPlaying {
                Button(action: keepPlaying.action) {
                    Text(keepPlaying.title)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.capsuleSecondary)
            }
        }
        .font(.subheadline.weight(.semibold))
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, keepPlaying == nil ? AppTheme.Spacing.xs : AppTheme.Spacing.s)
        .frame(minHeight: 44)
        .hudGlass(in: RoundedRectangle(cornerRadius: keepPlaying == nil ? 22 : AppTheme.Radius.tile,
                                       style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// A real-time match paused because someone's phone dropped (`LobbyState.isMatchPaused`): a warm scrim and a card
/// with "Waiting for Ben…". The host's card has the big "Keep playing without them". The game's own chrome (Leave,
/// menu) stays above it, so anyone can still leave.
private struct PausedForAwayCard: View {
    let names: String
    let keepPlaying: KeepPlayingButton?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // In landscape (375 pt tall) with large text the card can be taller than the screen: scroll then.
        ViewThatFits(in: .vertical) {
            card
            ScrollView { card }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KitchenPalette.contact.color.opacity(0.35))   // a warm scrim, never black
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            Image(systemName: "pause.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.boxRed)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .frame(width: 64, height: 64)
                .background(AppTheme.Surface.oat, in: .circle)
                .accessibilityHidden(true)
            Text("Waiting for \(names)\u{2026}")
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("The game is paused until they're back.")
                .textRole(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let keepPlaying {
                Button(action: keepPlaying.action) {
                    Label(keepPlaying.title, systemImage: keepPlaying.endsGame ? "flag.checkered" : "play.fill")
                }
                .buttonStyle(.bigPrimary)
            }
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: 380)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
    }
}
/// iPad: the game's window is too small to play in (`ScreenLayout.isTooSmallToPlay`), e.g. a landscape game in a
/// narrow Split View column. Covers the game; Leave stays usable on top.
private struct WindowTooSmallCard: View {
    var body: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.boxRed)
                .accessibilityHidden(true)
            Text("Make this window bigger to play")
                .font(.headline)
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Surface.base)
        .accessibilityElement(children: .combine)
    }
}
#endif
