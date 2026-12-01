#if os(iOS)
import SwiftUI

/// A quiet chrome control: a small printed paper square (`AppTheme.HUD.chromeButtonSize`, 32 pt, tight corners, a
/// fine ink outline and a small hard shadow) with an ink symbol, centred in a 44 pt hit target
/// (`AppTheme.HUD.hitTarget`). Solid, so it reads over a light 3D scene as well as on the shelf. Used for Leave, the game menu and How to play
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
            .font(.system(size: 13, weight: .heavy))
            .foregroundStyle(AppTheme.Ink.primary)
            .frame(width: AppTheme.HUD.chromeButtonSize, height: AppTheme.HUD.chromeButtonSize)
            .printedChrome()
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
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(AppTheme.Ink.primary)
                .frame(width: AppTheme.HUD.chromeButtonSize, height: AppTheme.HUD.chromeButtonSize)
                .printedChrome()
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

/// A Leave (xmark) chrome circle that asks before leaving. The confirmation is attached to the button itself, so
/// on iOS 26 it opens as a popover pointing at the X rather than floating in the middle of the screen (where it
/// pointed at whatever the game was showing).
///
///     ChromeLeaveButton(title: "Leave the game?", isPresented: $confirmingLeave) {
///         Button("Leave", role: .destructive, action: leave)
///         Button("Stay", role: .cancel) {}
///     } message: {
///         Text("The others can keep playing without you.")
///     }
extension View {
    /// The printed chrome square: paper, a fine ink outline and a 2 pt hard shadow.
    func printedChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
        return background(AppTheme.Surface.card, in: shape)
            .background { shape.fill(AppTheme.Shadow.print).offset(x: 2, y: 2) }
            .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine) }
    }
}

struct ChromeLeaveButton<Actions: View, Message: View>: View {
    let title: String
    @Binding var isPresented: Bool
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let message: () -> Message

    var body: some View {
        Button { isPresented = true } label: { ChromeCircleLabel(systemImage: "xmark") }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave")
            .confirmationDialog(title, isPresented: $isPresented, titleVisibility: .visible,
                                actions: actions, message: message)
    }
}

/// `ChromeLeaveButton` in a toolbar's cancellation slot, its confirmation anchored to the X.
struct ChromeLeaveToolbarItem<Actions: View, Message: View>: ToolbarContent {
    let title: String
    @Binding var isPresented: Bool
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let message: () -> Message

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            ChromeLeaveButton(title: title, isPresented: $isPresented, actions: actions, message: message)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}
#endif
