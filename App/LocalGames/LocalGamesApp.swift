import SwiftUI
import AppUI
import GameCatalog

/// The KTG iOS app.
///
/// This target is deliberately thin: every screen, the networking layer and all game logic live in the
/// `LocalGamesKit` Swift package (`Packages/LocalGamesKit`). The app only hosts the root scene and hands it the
/// catalog of games the home screen offers.
@main
struct LocalGamesApp: App {
    /// Keeps the app portrait except while a game asks for landscape (`.gameOrientation(.landscape)`).
    @UIApplicationDelegateAdaptor(GameOrientationAppDelegate.self) private var orientationDelegate

    var body: some Scene {
        WindowGroup {
            RootView(games: GameCatalog.all)
        }
    }
}
