#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// A running match: the game's own view (`game.makeView(for:)`) filling the screen under a native glass
/// toolbar with the game's symbol and title, "How to play", host round controls, and Leave with confirmation.
/// Toasts (including rejected moves) and haptics are layered on by `SessionContainerView`.
struct GameContainerView: View {
    let model: AppModel
    let session: any PlaySession
    let game: AnyGame
    let runtime: any ClientGameRuntime
    @State private var showingRules = false
    @State private var confirmingLeave = false
    @State private var confirmingEndRound = false

    private var host: HostSession? { session as? HostSession }
    private var isSolo: Bool { session.isOffline }

    var body: some View {
        game.makeView(for: runtime)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AppBackground(subtle: true) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let text = awayText {
                    AwayPill(text: text)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: awayText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Leave", systemImage: "xmark") { confirmingLeave = true }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: game.info.symbol)
                            .foregroundStyle(AppTheme.color(for: game.info))
                        Text(game.info.title)
                            .font(.headline)
                            .fontDesign(.rounded)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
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

/// A glass pill under the toolbar while the table waits for someone to come back.
private struct AwayPill: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
                .id(text)
                .transition(.opacity)
        } icon: {
            Image(systemName: "wifi.exclamationmark")
        }
        .font(.subheadline.weight(.semibold))
        .fontDesign(.rounded)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}
#endif
