import Foundation
import RealtimeKit

// MARK: - The pitcher's aim board (platform-free: where a touch on it aims)

/// The mapping between the pitcher's square aim board (`AimPad` in `BaseballControls`) and the strike zone: a
/// board `side` points across spans `±Baseball.aimLimit` both ways, up on screen is up in the zone, and the centre
/// is down the middle.
///
/// `mirrored` swaps left and right, both in the drawing and in where a touch aims, for a pitching camera behind the
/// mound (the batter's left is then the pitcher's right). The default, unmirrored, is the shot from behind the
/// plate, as it has always been.
public enum SpoonBallAimBoard {
    /// The zone point a touch at `location` (board coordinates, origin top-left) aims at.
    public static func zonePoint(_ location: CGPoint, side: CGFloat, mirrored: Bool = false) -> Vec2 {
        let limit = Baseball.aimLimit
        let x = (Double(location.x / side) * 2 - 1) * limit
        let y = -(Double(location.y / side) * 2 - 1) * limit
        return Vec2(mirrored ? -x : x, y)
    }

    /// Where the zone point `v` is drawn on the board (the inverse of `zonePoint`).
    public static func point(_ v: Vec2, side: CGFloat, mirrored: Bool = false) -> CGPoint {
        let limit = Baseball.aimLimit
        let x = mirrored ? -v.x : v.x
        return CGPoint(x: CGFloat((x / limit + 1) / 2) * side, y: CGFloat((1 - v.y / limit) / 2) * side)
    }
}
