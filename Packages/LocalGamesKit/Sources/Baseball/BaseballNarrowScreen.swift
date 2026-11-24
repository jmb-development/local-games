import Foundation

/// Spoon Ball's cameras on a screen squarer than a phone's (an iPad held sideways is 4:3 to about 1.5:1).
///
/// Every shot (`SpoonBallFraming.Shot`) is tuned on landscape phones, 667 x 375 (1.78:1) up to about 2.2:1, and
/// gives a vertical field of view, so on a squarer screen the same shot shows less of the field sideways: the
/// fence mugs, the bases at the edge of the field shot and the boxes the following camera keeps the ball and the
/// fielder in would fall off the sides. On such a screen the picture is widened instead: the vertical field of
/// view grows until the shot is as wide (for its height) as on a `phoneAspect` screen, so it takes in at least what
/// the SE does across and a little more top and bottom. The scene's camera, the throw targets drawn over the field
/// and the touch steering a fielder all project through the same scale (`SpoonBallFraming.Shot.depthAndPoint`,
/// `BaseballClient.groundPoint`), so a base ring stays on its base and a thumb still lands where it points.
/// On every phone (1.78:1 and wider) the scale is exactly 1, so phones are unchanged.
///
/// **The shots along the pitch don't widen** (`Shot.widening` 0: the batting shot, the batting side's pitch shot
/// and the pitcher's view from behind the mound, `alongThePitch`). They are a frame round the zone, not a field
/// that must keep its sides: widened, a 4:3 iPad showed the SE's picture across with a third more above and below,
/// so the zone shrank to a quarter of the height, the whole batter stood in the left third with an empty band of
/// wall over the zone (John's iPad Pro 13-inch screenshots, Nov 24). Not widened, they keep the phone's vertical
/// framing exactly and lose a little at the sides instead. The arithmetic at 4:3 (1376 x 1032, half-tangent `t`
/// of the shot's lens): across, a phone-shaped screen sees `1.75 t`, the iPad `1.333 t`, so it crops the SE's
/// picture to its middle 76 percent; up and down it sees the SE's `t`, so every piece keeps its share of the
/// height: the zone about a third of it (127 of 375 on the SE, about 350 of 1032), the pitcher in the zone's
/// opening, the back wall's foot at the middle with the same band of wall over it as on a phone, and the batter
/// cut by the top and bottom edges as on a phone, now standing in the left quarter (the 12 percent of the SE's
/// width off each side is tile and the fielders at the corners). What the cropped sides hold is nothing these
/// shots need (`BaseballPadFramingTests`).
public enum SpoonBallNarrowScreen {
    /// The narrowest screen the shots were framed for, as width over height: just under the SE's 667 x 375
    /// (1.779) and 16:9 (1.778), so no phone is ever widened.
    public static let phoneAspect: Float = 1.75

    /// How much of the widening the shots along the pitch take (`Shot.widening`): none.
    public static let alongThePitch: Float = 0

    /// How much to scale the tangent of half the vertical field of view on a `width` x `height` screen: 1 on a
    /// phone-shaped (or wider) screen, `phoneAspect / aspect` on a squarer one (1.31 at 4:3), and for a shot that
    /// takes only part of the widening (`widening` under 1) that share of the way from 1.
    public static func tangentScale(width: Float, height: Float, widening: Float = 1) -> Float {
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return 1 }
        let full = max(1, phoneAspect / (width / height))
        return 1 + (full - 1) * min(max(widening, 0), 1)
    }

    /// The vertical field of view (degrees) to draw a shot of `fieldOfView` (taking `widening` of the widening)
    /// with on a `width` x `height` screen.
    public static func fieldOfView(_ fieldOfView: Float, width: Float, height: Float, widening: Float = 1) -> Float {
        let scale = tangentScale(width: width, height: height, widening: widening)
        guard scale > 1 else { return fieldOfView }
        return 2 * atan(tan(fieldOfView / 2 * .pi / 180) * scale) * 180 / .pi
    }
}
