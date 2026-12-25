#if os(iOS)
import SwiftUI
import UIKit

// MARK: Declaring an orientation (game views)

/// Carries a game view's orientation request up to the game container. Use `.gameOrientation(_:)`, not this key.
public struct GameOrientationPreferenceKey: PreferenceKey {
    public static let defaultValue: GameOrientation? = nil
    public static func reduce(value: inout GameOrientation?, nextValue: () -> GameOrientation?) {
        value = GameOrientation.combine(value, nextValue())
    }
}

public extension View {
    /// Asks the game container to show this screen in `orientation`. Apply it anywhere inside a game's view; the
    /// most deeply nested declaration on screen wins, so a minigame can go landscape inside a portrait board.
    /// Nothing declared means portrait. Only takes effect while a match is playing.
    ///
    ///     MyArena().gameOrientation(.landscape)
    ///     if view.phase == .board { BoardView() } else { MinigameView().gameOrientation(.landscape) }
    ///
    /// On an iPad this also sizes the game (`ScreenLayout.gameFrame`): a landscape game in an upright window is
    /// letterboxed to 4:3 at the bottom, a portrait game in a wide window gets a centred column. It does so in the
    /// same layout pass the game first appears in, so a game never sees the wrong shape. Declare it once, at the root
    /// of the game's view (an inner declaration still wins the orientation, but only the outermost one sizes).
    func gameOrientation(_ orientation: GameOrientation) -> some View {
        modifier(GameFrameModifier(orientation: orientation))
            .transformPreference(GameOrientationPreferenceKey.self) { value in
                if value == nil { value = orientation }
            }
    }
}

private struct GameAreaKey: EnvironmentKey {
    static let defaultValue: CGSize? = nil
}

extension EnvironmentValues {
    /// iPad only: the space the game container has for the game (set by `GameContainerView`); `nil` on a phone,
    /// where the window always rotates to the game's orientation and the game gets all of it.
    var gameArea: CGSize? {
        get { self[GameAreaKey.self] }
        set { self[GameAreaKey.self] = newValue }
    }
}

/// Sizes a game on an iPad to `ScreenLayout.gameFrame` inside the container's `gameArea`. No change on a phone
/// (`gameArea` is nil there): every frame is given nil, which passes the layout straight through. Always the same view structure, so the game's state is
/// never reset when the iPad turns.
private struct GameFrameModifier: ViewModifier {
    let orientation: GameOrientation
    @Environment(\.gameArea) private var area

    private var frame: (width: CGFloat, height: CGFloat)? {
        guard let area, area.width > 0, area.height > 0 else { return nil }
        let f = ScreenLayout.gameFrame(for: orientation, width: Double(area.width), height: Double(area.height),
                                       device: .pad)
        return (CGFloat(f.width), CGFloat(f.height))
    }

    func body(content: Content) -> some View {
        let f = frame
        content
            // Only the outermost declaration sizes the game.
            .environment(\.gameArea, nil)
            // `nil` everywhere on a phone: these frames then pass the layout straight through.
            .frame(maxWidth: f?.width, maxHeight: f?.height)
            // A letterboxed landscape game sits at the bottom of an upright iPad, where the thumbs are; the
            // "Turn your iPad sideways" pill goes in the band above. A portrait column is centred.
            .frame(maxWidth: f == nil ? nil : .infinity, maxHeight: f == nil ? nil : .infinity,
                   alignment: orientation.isLandscape ? .bottom : .center)
    }
}

public extension DeviceKind {
    /// True when the app's window scene is in a portrait interface orientation (an iPad held upright).
    @MainActor static var interfaceIsPortrait: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.effectiveGeometry.interfaceOrientation.isPortrait ?? false
    }
}

private struct AppliedGameOrientationKey: EnvironmentKey {
    static let defaultValue: GameOrientation = .portrait
}

public extension EnvironmentValues {
    /// The orientation the game container has applied to the running game (portrait outside a match). In
    /// landscape the container shows only a small floating control cluster in the top-leading corner
    /// (`GameChrome.landscapeCorner`), so game views can use the whole safe area.
    var gameOrientation: GameOrientation {
        get { self[AppliedGameOrientationKey.self] }
        set { self[AppliedGameOrientationKey.self] = newValue }
    }
}

/// Layout facts about the game container's own controls.
public enum GameChrome {
    /// Gap between the safe area's top-leading corner and the controls' 44 pt hit targets.
    public static let cornerInset: CGFloat = 2

    /// In landscape the container's controls (Leave, and a menu with How to play / End this round) float as two
    /// quiet 32 pt glass circles, each centred in a 44 pt hit target, at the top-leading corner of the safe area.
    /// Keep important game UI out of this rectangle, measured from the safe area's top-leading corner
    /// (2 + 44 + 44 = 90 wide, 2 + 44 = 46 tall, plus a 2 pt margin).
    public static let landscapeCorner = CGSize(width: cornerInset + 2 * AppTheme.HUD.hitTarget + 2,
                                               height: cornerInset + AppTheme.HUD.hitTarget + 2)
}

// MARK: Applying it (app shell)

/// Rotates the window. The app delegate (`GameOrientationAppDelegate`) reports `supportedMask`, and `apply` asks
/// the window scene to rotate to it. Used by the game container; games never call this directly.
@MainActor
public final class OrientationController {
    public static let shared = OrientationController()

    /// The orientation currently applied.
    public private(set) var current: GameOrientation = .portrait

    /// The interface orientations the app allows right now. An iPad allows every orientation all the time: it is
    /// never rotated for the player (it may be in a Stage Manager or Split View window, where iPadOS ignores
    /// orientation locks anyway); games letterbox instead (`ScreenLayout.gameFrame`).
    public var supportedMask: UIInterfaceOrientationMask {
        if DeviceKind.current == .pad { return .all }
        return current.isLandscape ? .landscape : .portrait
    }

    private init() {}

    /// Allows only `orientation` and asks iOS to rotate there. Does nothing when it is already applied, and only
    /// records it on an iPad.
    public func apply(_ orientation: GameOrientation) {
        guard orientation != current else { return }
        current = orientation
        guard turnsWindow else { return }
        OrientationLog.note("apply \(orientation.rawValue)")
        request()
    }

    /// Asks iOS again for the applied orientation, for when a request made mid-presentation was dropped. Phone only.
    public func retry() {
        guard turnsWindow else { return }
        OrientationLog.note("retry \(current.rawValue)")
        request()
    }

    /// A phone's window is turned for the player, an iPad's never is: except on a debug screen, where nobody is there to
    /// turn the iPad and a picture of a landscape game should show it held sideways.
    private var turnsWindow: Bool {
        #if DEBUG
        if DebugScreens.requested != nil { return true }
        #endif
        return DeviceKind.current == .phone
    }

    private func request() {
        // An iPad only gets here on a debug screen (`turnsWindow`).
        let mask: UIInterfaceOrientationMask = DeviceKind.current == .phone ? supportedMask
            : current.isLandscape ? .landscapeRight : .portrait
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let vc = controller {
                    vc.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = vc.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                let text = error.localizedDescription
                Task { @MainActor in OrientationLog.note("geometry update refused: \(text)") }
            }
        }
    }
}

/// Debug-build log of the orientation hand-offs (requests, the curtain going up and down, the game revealed), with
/// a timestamp relative to the first entry so a run reads as a timeline. Filter Xcode's console on
/// "[orientation]". Compiled out of release builds.
enum OrientationLog {
    #if DEBUG
    @MainActor private static var start: ContinuousClock.Instant?
    #endif

    @MainActor static func note(_ message: @autoclosure () -> String) {
        #if DEBUG
        let now = ContinuousClock.now
        let origin = start ?? now
        if start == nil { start = now }
        let ms = Int((now - origin) / .milliseconds(1))
        let window = DeviceKind.interfaceIsPortrait ? "portrait" : "landscape"
        print("[orientation] +\(ms) ms \(message()) (window \(window))")
        #endif
    }
}

/// Install in the app target so iOS asks KTG which orientations are allowed (Info.plist lists portrait and both
/// landscapes for iPhone, all four for iPad; on an iPhone this narrows it to portrait except while a game asks for
/// landscape):
///
///     @UIApplicationDelegateAdaptor(GameOrientationAppDelegate.self) private var orientationDelegate
@MainActor
public final class GameOrientationAppDelegate: NSObject, UIApplicationDelegate {
    public func application(_ application: UIApplication,
                            supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationController.shared.supportedMask
    }
}

/// A small pill asking the player to turn the phone, shown only when iOS could not rotate for us; on an iPad, under a
/// landscape game letterboxed in an upright window.
struct RotateHint: View {
    let orientation: GameOrientation
    var device: DeviceKind = .phone

    private var deviceName: String { device == .pad ? "iPad" : "phone" }

    var body: some View {
        Label(orientation.isLandscape ? "Turn your \(deviceName) sideways" : "Turn your \(deviceName) upright",
              systemImage: orientation.isLandscape ? "rotate.right" : "rotate.left")
            .font(.headline)
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(minHeight: 44)
            .hudGlass()
            .accessibilityElement(children: .combine)
    }
}
#endif
