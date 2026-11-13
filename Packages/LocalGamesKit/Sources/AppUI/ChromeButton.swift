#if os(iOS)
import SwiftUI

/// A quiet round chrome control: a small glass circle (`AppTheme.HUD.chromeButtonSize`, 32 pt) with a secondary-ink
/// symbol, centred in a 44 pt hit target (`AppTheme.HUD.hitTarget`). Used for Leave, the game menu and How to play
/// in portrait toolbars and in the landscape corner (`GameChrome.landscapeCorner`), so they look the same everywhere.
/// In a toolbar, hide the bar's own glass with `.sharedBackgroundVisibility(.hidden)` so the circle is not doubled.
///
///     Button { leave() } label: { ChromeCircleLabel(systemImage: "xmark") }
///         .buttonStyle(.plain)
///         .accessibilityLabel("Leave")
struct ChromeCircleLabel: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(AppTheme.Ink.secondary)
            .frame(width: AppTheme.HUD.chromeButtonSize, height: AppTheme.HUD.chromeButtonSize)
            .hudGlass(in: Circle(), interactive: true)
            .frame(width: AppTheme.HUD.hitTarget, height: AppTheme.HUD.hitTarget)
            .contentShape(.rect)
            .accessibilityShowsLargeContentViewer()
    }
}

/// A chrome circle that opens a menu, the same 32 pt circle in a 44 pt hit target as `ChromeCircleLabel`.
///
/// The glass is drawn behind the `Menu`, not inside its label: on iOS 26 a `Menu` whose label carries a glass effect
/// lifts that glass to the label's whole bounds (the 44 pt hit target), so the menu circle came out about 44 pt wide
/// beside a 32 pt Leave circle. Here the label is only the symbol in the 44 pt hit area, and the 32 pt circle sits
/// under it, so both circles match and the layout footprint (`GameChrome.landscapeCorner`) is unchanged.
///
///     ChromeMenuCircle(systemImage: "ellipsis") { Button("How to play", action: rules) }
///         .accessibilityLabel("Game options")
struct ChromeMenuCircle<Items: View>: View {
    let systemImage: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        ZStack {
            // The visible circle: the symbol sits inside the glass, as in `ChromeCircleLabel`. Glass drawn as a
            // sibling behind the menu's own label came out on top of the symbol and hid it.
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: AppTheme.HUD.chromeButtonSize, height: AppTheme.HUD.chromeButtonSize)
                .hudGlass(in: Circle())
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // The menu itself: an empty 44 pt hit area over the circle.
            Menu {
                items()
            } label: {
                Color.clear
                    .frame(width: AppTheme.HUD.hitTarget, height: AppTheme.HUD.hitTarget)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
        }
        .frame(width: AppTheme.HUD.hitTarget, height: AppTheme.HUD.hitTarget)
        .accessibilityShowsLargeContentViewer()
    }
}

/// A Leave (xmark) chrome circle for a toolbar's cancellation slot. The caller keeps its own confirm step.
struct ChromeLeaveToolbarItem: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(action: action) { ChromeCircleLabel(systemImage: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Leave")
        }
        .sharedBackgroundVisibility(.hidden)
    }
}
#endif
