#if os(iOS)
import SwiftUI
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
    @State private var showingRules = false
    @State private var confirmingLeave = false
    @State private var confirmingEndRound = false
    /// What the game view declares with `.gameOrientation(_:)`; `nil` = portrait.
    @State private var declaredOrientation: GameOrientation?
    /// True when the screen is wider than tall (what iOS actually shows).
    @State private var isWide = false
    /// Shown when iOS has not rotated to the requested orientation after a moment.
    @State private var showingRotateHint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var host: HostSession? { session as? HostSession }
    private var isSolo: Bool { session.isOffline }
    private var orientation: GameOrientation {
        GameOrientation.resolved(declared: declaredOrientation, isPlaying: true)
    }
    private var isLandscape: Bool { orientation.isLandscape }
    private var orientationMismatch: Bool { isLandscape != isWide }

    var body: some View {
        game.makeView(for: runtime)
            .environment(\.gameOrientation, orientation)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onPreferenceChange(GameOrientationPreferenceKey.self) { value in declaredOrientation = value }
            .background { AppBackground(subtle: true) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !isLandscape, let text = awayText {
                    AwayPill(text: text)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // Landscape: no navigation bar; Leave and the menu float in a glass capsule in the top-leading corner
            // (`GameChrome.landscapeCorner`) and the away pill floats top-centre, so the game gets the full screen.
            .overlay(alignment: .topLeading) {
                if isLandscape {
                    LandscapeControls(onLeave: { confirmingLeave = true },
                                      onRules: { showingRules = true },
                                      onEndRound: host != nil && !isSolo ? { confirmingEndRound = true } : nil)
                        .padding(.leading, AppTheme.Spacing.xs)
                        .padding(.top, AppTheme.Spacing.xs)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if isLandscape, let text = awayText {
                    AwayPill(text: text)
                        .padding(.top, AppTheme.Spacing.xs)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if showingRotateHint {
                    RotateHint(orientation: orientation)
                        .padding(.bottom, AppTheme.Spacing.xl)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > proxy.size.height
            } action: { wide in
                isWide = wide
            }
            .onChange(of: orientation, initial: true) { _, wanted in
                OrientationController.shared.apply(wanted)
            }
            .onDisappear { OrientationController.shared.apply(.portrait) }
            // iOS normally rotates at once; only if it still hasn't after a moment, ask the player to turn the phone.
            .task(id: orientationMismatch) {
                guard orientationMismatch else {
                    showingRotateHint = false
                    return
                }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled && orientationMismatch { showingRotateHint = true }
            }
            .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
            .statusBarHidden(isLandscape)
            .persistentSystemOverlays(isLandscape ? .hidden : .automatic)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: awayText)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isLandscape)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: showingRotateHint)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Leave", systemImage: "xmark") { confirmingLeave = true }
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
                    Button("How to play", systemImage: "questionmark.circle") { showingRules = true }
                }
                if host != nil && !isSolo {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("End this round", systemImage: "arrow.uturn.backward") {
                                confirmingEndRound = true
                            }
                        } label: {
                            Label("Round options", systemImage: "ellipsis")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingRules) { RulesSheet(info: game.info) }
            .confirmationDialog(leaveTitle, isPresented: $confirmingLeave, titleVisibility: .visible) {
                Button(host != nil && !isSolo ? "End for everyone" : "Leave", role: .destructive) { model.leaveSession() }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text(leaveMessage)
            }
            .confirmationDialog("End this round?", isPresented: $confirmingEndRound, titleVisibility: .visible) {
                Button("End round", role: .destructive) { host?.returnToLobby() }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text("Everyone goes back to pick a game. Nobody wins this round.")
            }
    }

    private var leaveTitle: String {
        if isSolo { return "Stop playing?" }
        return host != nil ? "End the game for everyone?" : "Leave the game?"
    }

    /// "Waiting for Dad to reconnect…" while someone's seat is held for them; `nil` when nobody is away.
    private var awayText: String? {
        let names = session.lobby.awayPlayers.filter { $0.id != session.me.id }.map(\.name)
        guard !names.isEmpty else { return nil }
        return "Waiting for \(Self.list(names)) to reconnect\u{2026}"
    }

    /// "Dad", "Dad and Ava", "Dad, Ava and Ben".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private var leaveMessage: String {
        if model.isMidComputerMatch { return "Leaving now counts as a loss against the computer." }
        if isSolo { return "This game won't be saved." }
        if host != nil { return "You're the host, so the game ends for everyone." }
        // A match needs two players, so leaving a two-player game ends it for the one left behind.
        if session.lobby.players.count <= 2 { return "This ends the game for the other player." }
        return "The others can keep playing without you."
    }
}

/// The game container's controls in landscape: Leave, and a menu with How to play and (host) End this round, in one
/// small interactive glass capsule with ink symbols (a cream capsule under Reduce Transparency). Fits inside
/// `GameChrome.landscapeCorner`.
private struct LandscapeControls: View {
    let onLeave: () -> Void
    let onRules: () -> Void
    let onEndRound: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onLeave) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Leave")
            Rectangle()
                .fill(AppTheme.Line.hairline)
                .frame(width: 1, height: 20)
                .accessibilityHidden(true)
            Menu {
                Button("How to play", systemImage: "questionmark.circle", action: onRules)
                if let onEndRound {
                    Button("End this round", systemImage: "arrow.uturn.backward", action: onEndRound)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Game options")
        }
        .font(.body.weight(.bold))
        .foregroundStyle(AppTheme.Ink.primary)
        .buttonStyle(.plain)
        .padding(.horizontal, AppTheme.Spacing.xxs)
        .hudGlass(interactive: true)
    }
}

/// A glass pill under the toolbar (top-centre in landscape) while the table waits for someone to come back.
private struct AwayPill: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text(text)
                .id(text)
                .transition(.opacity)
        } icon: {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(AppTheme.Accent.terracotta)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
        }
        .font(.subheadline.weight(.semibold))
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .hudGlass()
        .accessibilityElement(children: .combine)
    }
}
#endif
