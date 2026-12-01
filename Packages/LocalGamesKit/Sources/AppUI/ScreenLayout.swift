import Foundation

// Size rules for iPad (and any big or oddly shaped window), kept platform-independent so they are unit-tested on
// Linux. The views apply them; see `GameContainerView` (game frame), `ThumbReach` users in the real-time games'
// controls, and the shell screens' `readableColumn()`.
//
// The iPad is not forced into an orientation: it may be held either way and, with Stage Manager or Split View, the
// app can be any window shape. So:
// - A landscape game (`.gameOrientation(.landscape)`) shown in a window taller than 4:3 wide is letterboxed to a 4:3
//   frame (iPad landscape is 4:3 to 1.43:1, an iPhone on its side about 2.2:1, so every landscape game already copes
//   with 4:3), sitting at the bottom where the thumbs are, and a "Turn your iPad sideways" pill sits in the spare
//   band above. A frame too small to play in (a narrow Split View column) asks for a bigger window instead.
// - A portrait game shown in a window wider than it is tall gets a centred square-at-most column, so phone-shaped
//   layouts never stretch across a landscape iPad.
// - Shell screens (home, lobby, join, results, sheets) keep their content in a readable column on a wide screen.
// - Touch controls on a big screen move in from the far edges and up off the bottom, where thumbs reach while the
//   hands hold the sides of an iPad.
// On an iPhone none of this changes anything: the window always matches the game's orientation there, and every
// size rule is the identity below iPad sizes.

/// Which kind of device runs the app. Read the real one with `DeviceKind.current` (iOS); tests pass it in.
public enum DeviceKind: String, Sendable, Hashable, CaseIterable {
    /// An iPhone: the app rotates the window to what the game asks for.
    case phone
    /// An iPad: any orientation, any window size; nothing is rotated for the player.
    case pad
}

/// Layout facts that depend only on the size of the space a screen gets.
public enum ScreenLayout {
    /// The shortest side, in points, from which a space counts as big (an iPad, or a large Stage Manager window).
    /// The biggest iPhone is 440 pt wide; the smallest iPad window in Split View is 320 pt wide, which stays compact.
    public static let bigShortSide: Double = 600

    /// True when a space of this size is big enough for iPad layouts (a short side of 600 pt or more).
    public static func isBig(width: Double, height: Double) -> Bool {
        min(width, height) >= bigShortSide
    }

    /// The narrowest a landscape game's frame may be relative to its height (4:3).
    public static let minLandscapeAspect: Double = 4.0 / 3.0

    /// The widest a portrait game's frame may be relative to its height (square).
    public static let maxPortraitAspect: Double = 1.0

    /// The size a game declaring `orientation` is laid out in, inside a window of `width` × `height`, on `device`.
    ///
    /// On an iPhone the game always gets the whole window (the window rotates to match). On an iPad a landscape game
    /// gets at most a 4:3-wide frame's height (letterboxed in a tall window) and a portrait game at most a square's
    /// width (pillarboxed in a wide window). The result is never larger than the window.
    public static func gameFrame(for orientation: GameOrientation, width: Double, height: Double,
                                 device: DeviceKind) -> (width: Double, height: Double) {
        guard device == .pad, width > 0, height > 0 else { return (width, height) }
        switch orientation {
        case .landscape:
            let maxHeight = width / minLandscapeAspect
            return (width, min(height, maxHeight))
        case .portrait:
            let maxWidth = height * maxPortraitAspect
            return (min(width, maxWidth), height)
        }
    }

    /// True when a landscape game on an iPad is letterboxed because the window is held upright (taller than 4:3),
    /// so the player is told they can turn the iPad for the full screen.
    public static func suggestsTurningSideways(for orientation: GameOrientation, width: Double, height: Double,
                                               device: DeviceKind) -> Bool {
        guard device == .pad, orientation == .landscape else { return false }
        return gameFrame(for: orientation, width: width, height: height, device: device).height < height - 1
    }

    /// The smallest spare band (in points) under or over a letterboxed game that the "Turn your iPad sideways"
    /// pill is shown in: room for the Leave capsule row, the 44 pt pill and margins, never over the game itself.
    public static let minHintBand: Double = 120

    /// The shortest side (in points) a game's frame needs to be playable; below it (a landscape game in a narrow
    /// Split View column or a small Stage Manager window) the player is asked to make the window bigger.
    public static let minPlayableSide: Double = 300

    /// True when an iPad held upright shows a landscape game letterboxed with a band big enough for the "Turn your
    /// iPad sideways" pill. Not when the iPad is already sideways (a narrow multitasking window letterboxes too, and
    /// turning would not help) and not when the band is too thin for the pill.
    public static func showsTurnHint(for orientation: GameOrientation, width: Double, height: Double,
                                     device: DeviceKind, interfaceIsPortrait: Bool) -> Bool {
        guard interfaceIsPortrait,
              suggestsTurningSideways(for: orientation, width: width, height: height, device: device) else {
            return false
        }
        let frame = gameFrame(for: orientation, width: width, height: height, device: device)
        return height - frame.height >= minHintBand
    }

    /// True when, on an iPad, the game's frame would be too small to play in (`minPlayableSide`).
    public static func isTooSmallToPlay(for orientation: GameOrientation, width: Double, height: Double,
                                        device: DeviceKind) -> Bool {
        guard device == .pad, width > 0, height > 0 else { return false }
        let frame = gameFrame(for: orientation, width: width, height: height, device: device)
        return min(frame.width, frame.height) < minPlayableSide
    }

    // MARK: Shell screens

    /// The widest the shell's main content column gets (home, lobby, join, host setup, results): about the width of
    /// a big phone in landscape, so rows of text and buttons stay a comfortable reach and read on an iPad.
    public static let readableWidth: Double = 640

    /// The widest a sheet's or a card's content gets on a big screen.
    public static let sheetWidth: Double = 560

    /// How many columns of box spines Home's shelf has for a content width: one on a phone (a spine is a full-width
    /// band), two from 600 pt (an iPad's column), so a spine is never narrower than about 280 pt. Accessibility text
    /// sizes keep one column unless the column is wide enough for two spines of about 440 pt.
    public static func shelfColumns(contentWidth: Double, accessibilityText: Bool) -> Int {
        if accessibilityText { return contentWidth >= 900 ? 2 : 1 }
        return contentWidth >= 600 ? 2 : 1
    }
}

/// Where the real-time games' touch controls sit on a big screen.
///
/// On a phone the sticks and buttons hug the bottom corners (8-16 pt from the edges), where the thumbs are. On an
/// iPad held by its sides the thumbs rest a little in from the side edges and up from the bottom, so the controls
/// layer gets extra insets there. Below iPad sizes every inset is zero, so phones are unchanged.
public enum ThumbReach {
    /// Extra inset from the left and right edges on a big screen: 3% of the width, between 20 and 48 pt.
    public static func sideInset(width: Double, height: Double) -> Double {
        guard ScreenLayout.isBig(width: width, height: height) else { return 0 }
        return min(48, max(20, width * 0.03))
    }

    /// Extra inset from the bottom edge on a big screen: 6% of the height, between 24 and 64 pt.
    public static func bottomInset(width: Double, height: Double) -> Double {
        guard ScreenLayout.isBig(width: width, height: height) else { return 0 }
        return min(64, max(24, height * 0.06))
    }
}
