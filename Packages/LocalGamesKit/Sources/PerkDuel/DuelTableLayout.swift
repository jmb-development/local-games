import Foundation
import RealtimeKit

/// How the tabletop is drawn on screen. The table is portrait-shaped (320 x 400 up to 384 x 480 world units), so in
/// landscape it is drawn a quarter turn clockwise: the simulation, the wire format and every rule stay exactly as
/// they are, only the picture (and the sticks, which are read in screen space) turn. Everyone at the table plays
/// in landscape, so every phone shows the same turned table.
///
/// Turned clockwise, world point (x, y) on a `W` x `H` table is drawn at (H - y, x) times the scale: the world's
/// top edge is the screen's right edge, its left edge the screen's top.
///
/// Plain Swift (no SwiftUI) so the maths is tested off the phone.
public struct DuelTableLayout: Hashable, Sendable {
    /// The table's size in world units (`PerkDuel.Arena.width` / `.height`).
    public var arena: Vec2
    /// Drawn a quarter turn clockwise.
    public var quarterTurn: Bool

    public init(arena: Vec2, quarterTurn: Bool) {
        self.arena = arena
        self.quarterTurn = quarterTurn
    }

    /// The drawn table's size in world units (width and height swap when turned).
    public var drawnSize: Vec2 { quarterTurn ? Vec2(arena.y, arena.x) : arena }

    /// Drawn width over height.
    public var aspect: Double { drawnSize.y > 0 ? drawnSize.x / drawnSize.y : 1 }

    /// Points per world unit when the table is drawn `width` points wide.
    public func scale(drawnWidth width: Double) -> Double {
        drawnSize.x > 0 ? width / drawnSize.x : 1
    }

    /// The upright way to draw the table in `box`, picking the quarter turn only when it draws the table larger.
    public static func fitting(arena: Vec2, in box: Vec2) -> DuelTableLayout {
        let upright = DuelTableLayout(arena: arena, quarterTurn: false)
        let turned = DuelTableLayout(arena: arena, quarterTurn: true)
        return turned.fittedScale(in: box) > upright.fittedScale(in: box) + 1e-9 ? turned : upright
    }

    /// Points per world unit when the drawn table is fitted inside `box`.
    public func fittedScale(in box: Vec2) -> Double {
        let size = drawnSize
        guard size.x > 0, size.y > 0, box.x > 0, box.y > 0 else { return 0 }
        return min(box.x / size.x, box.y / size.y)
    }

    /// Where world point `p` is drawn, in points from the drawn table's top-left corner.
    public func toScreen(_ p: Vec2, scale: Double) -> Vec2 {
        quarterTurn ? Vec2((arena.y - p.y) * scale, p.x * scale) : p * scale
    }

    /// A world direction as drawn on screen.
    public func screenDirection(_ d: Vec2) -> Vec2 {
        quarterTurn ? Vec2(-d.y, d.x) : d
    }

    /// A screen direction (a thumb's drag) in world terms, so pushing the stick right walks right on screen.
    public func worldDirection(_ d: Vec2) -> Vec2 {
        quarterTurn ? Vec2(d.y, -d.x) : d
    }

    /// The canvas rotation, radians clockwise (for counter-rotating avatars and text so they stay upright).
    public var rotation: Double { quarterTurn ? .pi / 2 : 0 }
}

/// The landscape screen: a thumb rail on each side (move stick, scores on the left; status, health, pea bowl,
/// dodge and the aim stick on the right) and the turned table between them, as tall as the screen allows.
public struct DuelLandscapeLayout: Hashable, Sendable {
    /// Narrowest a side rail may get: a stick ring (`DuelStick.travel * 2 + 24`) plus a little air.
    public static let minRail: Double = DuelStick.travel * 2 + 24 + 8

    public var table: DuelTableLayout
    /// The drawn table's size in points.
    public var tableSize: Vec2
    /// Each side rail's width in points.
    public var rail: Double

    /// Lays out a `screen`-sized (safe area) landscape screen for a table of `arena` world units.
    public init(screen: Vec2, arena: Vec2, padding: Double = 6) {
        let box = Vec2(max(screen.x - 2 * Self.minRail, 1), max(screen.y - 2 * padding, 1))
        table = DuelTableLayout.fitting(arena: arena, in: box)
        let scale = table.fittedScale(in: box)
        tableSize = table.drawnSize * scale
        rail = max((screen.x - tableSize.x) / 2, 0)
    }
}
