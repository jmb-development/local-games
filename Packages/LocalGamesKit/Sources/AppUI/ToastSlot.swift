#if os(iOS)
import SwiftUI

// MARK: A game's one top banner slot (game views declare it; the session container fills it)

/// Carries a game's top banner slot up to the session container. Use `.sessionToastSlot()`, not this key.
public struct ToastSlotPreferenceKey: PreferenceKey {
    public static let defaultValue: Anchor<CGRect>? = nil
    public static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

public extension View {
    /// Marks this view's bounds as the game's one top banner slot. While a game declares one, session toasts
    /// (announcements and refused moves) show there one at a time, the newest replacing the one before
    /// (`ToastOverlay`), instead of stacking over the top of the screen; and the game hides its own banner in
    /// the slot while `\.sessionToastShowing` is true, so two banners never draw over each other. Without a
    /// slot, toasts stack at the top as ever.
    func sessionToastSlot() -> some View {
        anchorPreference(key: ToastSlotPreferenceKey.self, value: .bounds) { $0 }
    }
}

private struct SessionToastShowingKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// True while the session shows a toast (set by the session container). A game that declares a
    /// `sessionToastSlot()` steps its own banner in that slot aside meanwhile.
    var sessionToastShowing: Bool {
        get { self[SessionToastShowingKey.self] }
        set { self[SessionToastShowingKey.self] = newValue }
    }
}
#endif
