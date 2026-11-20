import Foundation
import AppUI

/// Which way the phone is held, phase by phase. The board, bake-offs, results and awards are portrait. The
/// stick-driven arena minigames (Crumb Grab, Plate Shove, Pea Roll) go landscape: a square arena as tall as the
/// screen with a thumb rail either side (stick left, Dash right). The phone turns at the intro card (so the 3-2-1
/// is read already sideways and play never starts mid-rotation) and turns back for the results.
///
/// Tap, timing and memory minigames stay portrait: they are one-thumb games whose tall layouts (lists, grids,
/// bowls, the noodle between team columns) gain nothing from turning, and every rotation is a moment of
/// fumbling on a call, so turning only for the games that use two thumbs keeps it rare.
extension MinigameKind {
    /// Played in landscape (the real-time stick games).
    public var prefersLandscape: Bool { isRealtime }
}

extension PartyBoard {
    /// The orientation the screen asks for in `phase` (with `mini` the minigame on the table, if any).
    public static func screenOrientation(phase: Phase, mini: MinigameKind?) -> GameOrientation {
        switch phase {
        case .miniIntro, .miniPlay:
            return mini?.prefersLandscape == true ? .landscape : .portrait
        default:
            return .portrait
        }
    }
}

/// The landscape arena screen's maths: a square arena centred and as tall as the screen allows, with a rail
/// either side at least wide enough for the stick's resting ring. Plain Swift so it is tested off the phone.
public struct ArenaLandscapeLayout: Hashable, Sendable {
    /// Narrowest a rail may get: the resting stick ring (156 points) plus a little air.
    public static let minRail: Double = 168

    /// The square arena's side, in points.
    public var side: Double
    /// Each rail's width, in points.
    public var rail: Double

    public init(width: Double, height: Double, padding: Double = 8) {
        let w = max(width, 0), h = max(height, 0)
        side = max(0, min(h - 2 * padding, w - 2 * Self.railMinimum(width: w, height: h)))
        rail = max(0, (w - side) / 2)
    }

    /// The narrowest a rail may get on a screen this size: `minRail`, plus on a big screen (an iPad) the
    /// `ThumbReach` side inset, so the stick's ring and the Dash button sit in from the edges where the thumbs of
    /// hands holding an iPad by its sides rest (the arena gives up a little width; phones are unchanged).
    public static func railMinimum(width: Double, height: Double) -> Double {
        minRail + ThumbReach.sideInset(width: width, height: height)
    }

    /// A screen this shape gets the landscape arena layout (a little wider than square, so a phone part-way
    /// through turning doesn't flip between layouts).
    public static func isWide(width: Double, height: Double) -> Bool { width > height * 1.15 }
}
