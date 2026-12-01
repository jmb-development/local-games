#if os(iOS)
import SwiftUI
import GameCore

/// Name the game (defaults to "<name>'s game"), optionally pick which one, then start hosting. On a FaceTime
/// call the main button plays over FaceTime instead, and "Host for phones nearby" sits under it. A short
/// "how friends join" card says what to tell the others. The first time on this phone, hosting nearby shows
/// `LocalNetworkPrimerView` first, because advertising is what makes iOS ask about the Local Network.
struct HostSetupView: View {
    let model: AppModel
    let gameID: String?
    @State private var sessionName = ""
    @State private var chosenGameID: String?
    @State private var didLoad = false
    @State private var showingPrimer = false
    /// Continue was tapped on the primer: host once the sheet has finished closing (a full-screen cover presented
    /// mid-dismissal can fail to appear).
    @State private var hostAfterPrimer = false
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var multiplayerGames: [AnyGame] { model.visibleGames.filter { $0.info.supportsMultiplayer } }
    private var isInCall: Bool { sharePlay?.isInCall == true }
    /// The Wi-Fi radio as the interface list shows it (`WiFiOffCard`).
    @State private var wifi = WiFiRadio.unknown

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $sessionName)
                    .font(.title3.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .creamListRow()
            } header: {
                EyebrowHeader("Name")
            } footer: {
                Text("Friends see this name when they tap Join.")
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            Section {
                Picker(selection: $chosenGameID) {
                    Text("Decide in the lobby").tag(String?.none)
                    ForEach(multiplayerGames) { game in
                        Label(game.info.title, systemImage: game.info.symbol).tag(String?.some(game.id))
                    }
                } label: {
                    Text("Game").foregroundStyle(AppTheme.Ink.primary)
                }
                .pickerStyle(.navigationLink)
                .creamListRow()
                if let game = model.game(id: chosenGameID) {
                    GameSummaryRow(info: game.info, saucerSize: 48)
                        .padding(.vertical, AppTheme.Spacing.xxs)
                        .creamListRow()
                }
            } header: {
                EyebrowHeader("Game")
            }
            Section {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    if isInCall {
                        StepRow(number: 1, text: "Tap Play on the call below.", systemImage: "shareplay")
                        StepRow(number: 2, text: "Everyone on your call gets a prompt to join, wherever they are.")
                        StepRow(number: 3, text: "When they're in, tap Start.")
                    } else {
                        StepRow(number: 1, text: "Tap Start hosting below.", systemImage: "antenna.radiowaves.left.and.right")
                        StepRow(number: 2, text: "Friends nearby open KTG, tap Join and pick \u{201C}\(displayName)\u{201D}.",
                                systemImage: "person.badge.plus")
                        StepRow(number: 3, text: "When everyone's in, tap Start.")
                    }
                }
                .padding(.vertical, AppTheme.Spacing.xxs)
                .creamListRow()
                if isInCall {
                    // Both phones need KTG: the share is right where the host is telling people how to join.
                    InviteShareButton(title: "Send KTG to someone on the call")
                        .padding(.vertical, AppTheme.Spacing.xxs)
                        .creamListRow()
                }
                if !isInCall {
                    if wifi == .off {
                        WiFiOffCard()
                            .creamListRow()
                    }
                    Label("Keep your devices close. No internet needed.", systemImage: "wave.3.right")
                        .creamListRow()
                    Label(NearbyTip.text, systemImage: "wifi")
                        .creamListRow()
                    Label("Playing with someone far away? Start a phone or FaceTime call first, then come back here.",
                          systemImage: "video.fill")
                        .creamListRow()
                }
            } header: {
                EyebrowHeader("How friends join")
            }
            .font(.subheadline)
            .foregroundStyle(AppTheme.Ink.secondary)
        }
        .scrollContentBackground(.hidden)
        // On an iPad the form sits in a readable centred column (the backdrop still fills the window). No change on
        // a phone, which is narrower than the column.
        .readableColumn()
        .background { AppBackground() }
        .tint(AppTheme.accent)
        .navigationTitle("Host a game")
        .safeAreaBar(edge: .bottom) {
            GlassEffectContainer(spacing: AppTheme.Spacing.s) {
                VStack(spacing: AppTheme.Spacing.s) {
                    // On a FaceTime call: everyone on the call can join, wherever they are.
                    if let sharePlay, sharePlay.isInCall {
                        Button {
                            Task { await sharePlay.startOnCall(sessionName: sessionName, gameID: chosenGameID) }
                        } label: {
                            Label(sharePlay.isStarting ? "Starting\u{2026}" : "Play on the call", systemImage: "shareplay")
                        }
                        .buttonStyle(.bigPrimary(tint: AppTheme.Accent.sage))
                        .disabled(sharePlay.isStarting)
                        hostButton("Host for players nearby")
                            .buttonStyle(.bigSecondary)
                    } else {
                        hostButton("Start hosting")
                            .buttonStyle(.bigPrimary)
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xs)
            // The buttons stay in the form's column on an iPad rather than stretching edge to edge.
            .readableColumn()
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: isInCall)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: chosenGameID)
        .onAppear { WiFiRadio.debugLog("host setup") }
        .watchingWiFi($wifi)
        .sheet(isPresented: $showingPrimer, onDismiss: {
            guard hostAfterPrimer else { return }
            hostAfterPrimer = false
            startHosting()
        }) {
            LocalNetworkPrimerView(continueTitle: "Start hosting") {
                hostAfterPrimer = true
                showingPrimer = false
            }
            .shellSheetSizing()
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            sessionName = model.profile.defaultSessionName
            chosenGameID = model.game(id: gameID)?.info.supportsMultiplayer == true ? gameID : nil
        }
    }

    /// The name friends will see in their Join list (the default if the field is empty).
    private var displayName: String {
        let trimmed = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? model.profile.defaultSessionName : trimmed
    }

    private func hostButton(_ title: String) -> some View {
        Button {
            if LocalNetworkPrimer.isNeeded() {
                showingPrimer = true
            } else {
                startHosting()
            }
        } label: {
            Label(title, systemImage: "antenna.radiowaves.left.and.right")
        }
    }

    private func startHosting() {
        model.host(sessionName: sessionName, gameID: chosenGameID)
    }
}
#endif
