#if os(iOS)
import SwiftUI

// MARK: A game's one top banner slot (game views declare it; the session container fills it)

/// A game's top banner slot: where it is, and whether the game's own banner holds it now.
public struct ToastSlot {
    public var bounds: Anchor<CGRect>
    /// The game's own banner has the slot (a moment that must not be hidden, such as a home run): toasts wait,
    /// unshown and with their clocks stopped, until it ends (`ToastQueue.held`).
    public var holding: Bool
}

/// Carries a game's top banner slot up to the session container. Use `.sessionToastSlot()`, not this key.
public struct ToastSlotPreferenceKey: PreferenceKey {
    public static let defaultValue: ToastSlot? = nil
    public static func reduce(value: inout ToastSlot?, nextValue: () -> ToastSlot?) {
        value = nextValue() ?? value
    }
}

public extension View {
    /// Marks this view's bounds as the game's one top banner slot. While a game declares one, session toasts
    /// (announcements and refused moves) show there one at a time, the newest replacing the one before
    /// (`ToastOverlay`), instead of stacking over the top of the screen. Who has the slot is a fixed priority the
    /// game decides: while `holding` (its own banner must stay, such as a home run) the toasts wait unshown and
    /// show once it ends; otherwise a toast has it and the game steps its lesser banners aside while
    /// `\.sessionToastShowing` is true. Two banners never draw over each other. Without a slot, toasts stack at
    /// the top as ever.
    func sessionToastSlot(holding: Bool = false) -> some View {
        anchorPreference(key: ToastSlotPreferenceKey.self, value: .bounds) { ToastSlot(bounds: $0, holding: holding) }
            // A game without a hint slot of its own gets its first-time hints here, treated as a toast.
            .transformAnchorPreference(key: GameHintPlacesKey.self, value: .bounds) { places, anchor in
                places.toast = GameHintPlacesKey.ToastPlace(bounds: anchor, holding: holding)
            }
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
