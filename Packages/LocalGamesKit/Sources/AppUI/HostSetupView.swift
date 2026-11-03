#if os(iOS)
import SwiftUI
import GameCore

/// Name the game (defaults to "<name>'s game"), optionally pick which one, then start hosting. On a FaceTime
/// call the main button plays over FaceTime instead, and "Host for phones nearby" sits under it.
struct HostSetupView: View {
    let model: AppModel
    let gameID: String?
    @State private var sessionName = ""
    @State private var chosenGameID: String?
    @State private var didLoad = false
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?

    private var multiplayerGames: [AnyGame] { model.visibleGames.filter { $0.info.supportsMultiplayer } }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $sessionName)
                    .font(.title3.weight(.semibold))
                    .fontDesign(.rounded)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
            } header: {
                Text("Name")
            } footer: {
                Text("Friends see this name when they tap Join.")
            }
            Section {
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
                if let sharePlay, sharePlay.isInCall {
                    Label("Everyone on your FaceTime call can join, wherever they are.", systemImage: "shareplay")
                } else {
                    Label("Keep phones close, with Wi-Fi or Bluetooth turned on.", systemImage: "wave.3.right")
                    Label("No internet needed.", systemImage: "wifi.slash")
                    Label("Playing with someone far away? Start a FaceTime call first, then come back here.",
                          systemImage: "video.fill")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .scrollContentBackground(.hidden)
        .background { AppBackground() }
        .navigationTitle("Host a game")
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                // On a FaceTime call: everyone on the call can join, wherever they are.
                if let sharePlay, sharePlay.isInCall {
                    Button {
                        Task { await sharePlay.startOnCall(sessionName: sessionName, gameID: chosenGameID) }
                    } label: {
                        Label(sharePlay.isStarting ? "Starting\u{2026}" : "Play on FaceTime", systemImage: "shareplay")
                    }
                    .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
                    .disabled(sharePlay.isStarting)
                    hostButton("Host for phones nearby")
                        .buttonStyle(.bigSecondary)
                } else {
                    hostButton("Start hosting")
                        .buttonStyle(.bigPrimary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .animation(.snappy, value: sharePlay?.isInCall)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            sessionName = model.profile.defaultSessionName
            chosenGameID = model.game(id: gameID)?.info.supportsMultiplayer == true ? gameID : nil
        }
    }

    private func hostButton(_ title: String) -> some View {
        Button {
            model.host(sessionName: sessionName, gameID: chosenGameID)
        } label: {
            Label(title, systemImage: "antenna.radiowaves.left.and.right")
        }
    }
}
#endif
