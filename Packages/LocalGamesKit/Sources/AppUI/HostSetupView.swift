#if os(iOS)
import SwiftUI
import GameCore

/// Name the session (defaults to "<name>'s game"), optionally pick the game, then open the lobby.
struct HostSetupView: View {
    let model: AppModel
    let gameID: String?
    @State private var sessionName = ""
    @State private var chosenGameID: String?
    @State private var didLoad = false
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    private var multiplayerGames: [AnyGame] { model.games.filter { $0.info.supportsMultiplayer } }

    var body: some View {
        Form {
            Section {
                TextField("Session name", text: $sessionName)
                    .font(.title3.weight(.semibold))
                    .fontDesign(.rounded)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
            } header: {
                Text("Session name")
            } footer: {
                Text("Friends see this name when they tap Join a game.")
            }
            Section("Game") {
                Picker("Game", selection: $chosenGameID) {
                    Text("Decide in the lobby").tag(String?.none)
                    ForEach(multiplayerGames) { game in
                        Label(game.info.title, systemImage: game.info.symbol).tag(String?.some(game.id))
                    }
                }
                .pickerStyle(.navigationLink)
                if let game = model.game(id: chosenGameID) {
                    Label(game.info.playersText, systemImage: "person.2.fill")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Label("Keep phones close, with Wi-Fi or Bluetooth turned on.", systemImage: "wave.3.right")
                Label("No internet needed.", systemImage: "wifi.slash")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .scrollContentBackground(.hidden)
        .background { AppBackground() }
        .navigationTitle("Host a game")
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 10) {
                // On a FaceTime call: everyone on the call can join, wherever they are.
                if let sharePlay, sharePlay.isInCall {
                    Button {
                        Task { await sharePlay.startOnCall(sessionName: sessionName, gameID: chosenGameID) }
                    } label: {
                        Label("Play over FaceTime", systemImage: "shareplay")
                    }
                    .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                    .disabled(sharePlay.isStarting)
                }
                Button {
                    model.host(sessionName: sessionName, gameID: chosenGameID)
                } label: {
                    Label(sharePlay?.isInCall == true ? "Host for phones nearby" : "Open the lobby",
                          systemImage: "door.left.hand.open")
                }
                .buttonStyle(.bigPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            sessionName = model.profile.defaultSessionName
            chosenGameID = model.game(id: gameID)?.info.supportsMultiplayer == true ? gameID : nil
        }
    }
}
#endif
