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
public enum SpoonBallNarrowScreen {
    /// The narrowest screen the shots were framed for, as width over height: just under the SE's 667 x 375
    /// (1.779) and 16:9 (1.778), so no phone is ever widened.
    public static let phoneAspect: Float = 1.75

    /// How much to scale the tangent of half the vertical field of view on a `width` x `height` screen: 1 on a
    /// phone-shaped (or wider) screen, `phoneAspect / aspect` on a squarer one (1.31 at 4:3).
    public static func tangentScale(width: Float, height: Float) -> Float {
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return 1 }
        return max(1, phoneAspect / (width / height))
    }

    /// The vertical field of view (degrees) to draw a shot of `fieldOfView` with on a `width` x `height` screen.
    public static func fieldOfView(_ fieldOfView: Float, width: Float, height: Float) -> Float {
        let scale = tangentScale(width: width, height: height)
        guard scale > 1 else { return fieldOfView }
        return 2 * atan(tan(fieldOfView / 2 * .pi / 180) * scale) * 180 / .pi
    }
}
