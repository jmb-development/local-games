import Foundation

// MARK: - The top slot (platform-free: where the top row's one banner goes, and which banner it is)

/// The top row between the app's Leave and menu circles and the scoreboard is one slot, and only one banner is in
/// it at a time. Three things want it: the batting shot's turn strip, the home run banner, and the app's toasts
/// (an announcement, or a refused move such as "The pitch hasn't reached you yet"). The newest wins: a toast takes
/// the slot (the app draws it there, one at a time, the newest replacing the one before; `sessionToastSlot()` in
/// AppUI) and the strip or the banner steps aside until it has gone, then comes back. Nothing in the top row is
/// ever drawn over anything else.
public enum SpoonBallTopSlot {
    /// What the slot shows.
    public enum Occupant: Sendable, Hashable {
        case toast, homeRun, turnStrip, empty
    }

    /// What the slot shows when a toast is up (`toast`), a home run banner is due (`homeRun`) and the batting
    /// shot's turn strip would show (`turnStrip`). The newest comes first: a toast over the banner, the banner
    /// (a moment in the play) over the strip.
    public static func occupant(toast: Bool, homeRun: Bool, turnStrip: Bool) -> Occupant {
        if toast { return .toast }
        if homeRun { return .homeRun }
        if turnStrip { return .turnStrip }
        return .empty
    }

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
