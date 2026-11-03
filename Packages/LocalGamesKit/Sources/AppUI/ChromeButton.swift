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
