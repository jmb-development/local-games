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
                            Button("End round, back to lobby", systemImage: "arrow.uturn.backward") {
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
                Button("Back to lobby", role: .destructive) { host?.returnToLobby() }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text("Everyone goes back to the lobby. Nobody wins this round.")
            }
    }

    private var leaveTitle: String {
        if isSolo { return "Stop playing?" }
        return host != nil ? "End the session?" : "Leave the game?"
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
#endif
