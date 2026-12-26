#if os(iOS)
import SwiftUI
import GameCore

/// The whole app: home with its navigation stack (host setup, join), and the running session shown full screen
/// (lobby, game, standings). The app target's `WindowGroup` contains just this.
///
///     WindowGroup { RootView(games: GameCatalog.all) }
public struct RootView: View {
    @State private var model: AppModel
    @State private var sharePlay = SharePlayController()

    /// Creates the app UI for `games`, with the profile and vs-computer records stored in `UserDefaults`.
    public init(games: [AnyGame]) {
        KTGFonts.register()
        let saved = UserDefaultsProfileStore()
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: saved.load() != nil)
        #if DEBUG
        let hostTransport = DebugScreens.hostTransport(for: DebugScreens.requested)
        let store: any ProfileStore = DebugScreens.requested == nil
            ? saved : InMemoryProfileStore(profile: DebugScreens.profile)
        #else
        let store = saved
        let hostTransport: AppModel.HostTransportFactory? = nil
        #endif
        _model = State(initialValue: AppModel(games: games, store: store,
                                              computerRecords: UserDefaultsComputerRecordStore(),
                                              hostTransport: hostTransport, preferences: .standard))
    }

    /// Creates the app UI around an existing model (previews, UI tests).
    public init(model: AppModel) {
        KTGFonts.register()
        _model = State(initialValue: model)
    }

    /// The view content.
    public var body: some View {
        RootContent(model: model)
            // Atkinson Hyperlegible for any text that doesn't pick a role or font of its own.
            .font(.ktg(.body))
            .environment(sharePlay)
            // Listen for SharePlay sessions from launch on, so accepting a friend's invite opens their lobby.
            .task { sharePlay.attach(model) }
    }
}

private struct RootContent: View {
    @Bindable var model: AppModel
    @Environment(SharePlayController.self) private var sharePlay: SharePlayController?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $model.path) {
            HomeView(model: model)
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case let .hostSetup(gameID):
                        HostSetupView(model: model, gameID: gameID)
                    case .join:
                        JoinView(model: model)
                    case .rejoin:
                        RejoinView(model: model)
                    }
                }
        }
        // A game started from a sheet: "Starting …" covers Home as the sheet slides away, and the session appears
        // over it (without a slide) showing the same card, so Home never flashes between the two.
        .overlay {
            if let game = model.launchingGame {
                GameCurtainCard(game: game, animatesEntrance: false)
                    .transition(.opacity)
            }
        }
        .fullScreenCover(item: $model.activeSession) { active in
            SessionContainerView(model: model, active: active)
        }
        // Back in the app: a saved rejoin record may have gone stale (or still be worth offering). Leaving it:
        // stamp the record with now, as the app may be killed from the background.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.refreshRejoinOffer()
            case .background: model.sceneDidEnterBackground()
            default: break
            }
        }
        .alert("SharePlay", isPresented: Binding(get: { model.sharePlayNotice != nil },
                                                 set: { if !$0 { model.sharePlayNotice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.sharePlayNotice ?? "")
        }
        // Here rather than on Home so it can show over Host setup and the game detail sheet too.
        .alert("SharePlay", isPresented: Binding(get: { sharePlay?.errorMessage != nil },
                                                 set: { if !$0 { sharePlay?.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharePlay?.errorMessage ?? "")
        }
        // Keep the screen awake while in a session: an auto-locked phone is suspended and drops off the radio,
        // which on the host ends the game for everyone. Cleared again when the session closes.
        .onChange(of: model.activeSession?.id, initial: true) { _, id in
            UIApplication.shared.isIdleTimerDisabled = id != nil
            // Everything outside a running match is portrait; a game left in landscape never leaks back home.
            if id == nil { OrientationController.shared.apply(.portrait) }
        }
    }
}
#endif
