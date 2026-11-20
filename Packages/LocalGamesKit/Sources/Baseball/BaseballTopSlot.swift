import Foundation

// MARK: - The top slot (platform-free: where the top row's one banner goes, and which banner it is)

/// The top row between the app's Leave and menu circles and the scoreboard is one slot, and only one banner is in
/// it at a time. Three things want it: the batting shot's turn strip, the home run banner, and the app's toasts
/// (an announcement, or a refused move such as "The pitch hasn't reached you yet"). Who has it is a fixed
/// priority, not whichever came last: the home run banner first (a toast that comes during it waits, its clock
/// stopped, and shows once the banner ends; `sessionToastSlot(holding:)` in AppUI), then a toast (the app draws it
/// there, one at a time, a newer toast replacing the one showing), then the strip, which steps aside while a
/// toast is up. Nothing in the top row is ever drawn over anything else.
public enum SpoonBallTopSlot {
    /// What the slot shows.
    public enum Occupant: Sendable, Hashable {
        case toast, homeRun, turnStrip, empty
    }

    /// What the slot shows when a toast is up (`toast`), a home run banner is due (`homeRun`) and the batting
    /// shot's turn strip would show (`turnStrip`), by fixed priority: the banner (a moment that must not be
    /// missed), then a toast, then the strip.
    public static func occupant(toast: Bool, homeRun: Bool, turnStrip: Bool) -> Occupant {
        if homeRun { return .homeRun }
        if toast { return .toast }
        if turnStrip { return .turnStrip }
        return .empty
    }

    /// Whether the game holds the slot against the app's toasts (`sessionToastSlot(holding:)`): while the home
    /// run banner is due, so a toast never hides it. Not while the match is paused (`paused`): the banner stands
    /// still under the pause scrim then, and holding would keep a toast (say, who dropped) unseen for the whole
    /// pause. A toast shown meanwhile waits again, with its full time, if the banner is still due on resume.
    public static func holdsAgainstToasts(homeRun: Bool, paused: Bool = false) -> Bool {
        !paused && occupant(toast: true, homeRun: homeRun, turnStrip: false) != .toast
    }

    /// Where a toast is drawn in `slot`: centred on it, at least `toastHeight` (a full touch target) tall.
    public static func toastRect(in slot: CGRect) -> CGRect {
        let height = max(slot.height, toastHeight)
        return CGRect(x: slot.minX, y: slot.midY - height / 2, width: slot.width, height: height)
    }

    /// The least height of a toast in the slot (the same as AppUI's `ToastQueue.slotToastHeight`).
    public static let toastHeight: CGFloat = 44

    /// Gap between the slot and the app's circles on one side and the scoreboard on the other.
    public static let gap: CGFloat = 8
}

extension SpoonBallLayout {
    /// The top slot: the top row from just right of the app's Leave and menu circles to just left of the
    /// scoreboard, as tall as the scoreboard. The turn strip and the home run banner lie inside it; toasts are
    /// drawn in it (`SpoonBallTopSlot`).
    public var topSlot: CGRect {
        let left = leading + Self.chromeSize.width + SpoonBallTopSlot.gap
        let right = scoreboard.minX - SpoonBallTopSlot.gap
        return CGRect(x: left, y: Self.topMargin, width: max(0, right - left), height: Self.scoreboardSize.height)
    }
}
