import GameCore

/// Where the Spoon Ball pitch camera sits and where the batter and pitcher stand while a pitch is on its way, so
/// the whole flight, from the pitcher's hand to the plate, stays in sight. Kept platform-free (plain `SIMD3`
/// maths) so the sight lines are unit-tested; `SpoonBallScene` draws from these numbers.
///
/// World mapping (as in `SpoonBallScene`): field point (x, y) sits at world (x, height, -y); the strike zone is the
/// plane z = 0, centred `zoneY` above the table; the camera looks down -z toward the outfield.
public enum SpoonBallFraming {
    /// Strike zone: centre height above the table and world units per zone unit.
    public static let zoneY: Float = 3.2
    public static let zoneScale: Float = 1.2
    /// Where the pitcher lets go (z).
    public static let releaseZ: Float = -18
    /// The cutting-board infield's top (the batter stands on it).
    public static let boardTop: Float = 0.4

    /// The pitch camera: up and a little to the first-base side of the plate, looking down about 12 degrees past
    /// the zone to the mound. From here the catcher would stand on the sight line (it is hidden while the pitch
    /// camera is up), the batter stands well clear on the third-base side, and the pitcher stands just behind and
    /// beside the release point, so the ball leaves the hand in front of the body.
    public static let pitchEye = SIMD3<Float>(1.8, 6.6, 10)
    public static let pitchLook = SIMD3<Float>(-0.3, 2.6, -8)
    public static let pitchFieldOfView: Float = 40

    /// The batter's feet: beside the plate on the third-base side (the spoon's hands sit 1.2 toward the plate).
    public static let batterSpot = SIMD3<Float>(-4.2, boardTop, 0.6)
    /// The pitcher's feet (x, z) while the pitch camera is up: behind the release point and to its third-base side.
    public static let pitcherSpot = SIMD2<Float>(Float(Baseball.releasePoint.x) * zoneScale - 1.5, releaseZ - 1.6)

    /// A standing figurine's size, for sight-line checks: height from its feet and the radius of its widest part.
    public static let figureHeight: Float = 5.6
    public static let figureRadius: Float = 1.5

    /// A pitch point (zone units, depth 0 at the hand ... 1 at the plate) in the world.
    public static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        SIMD3(Float(point.x) * zoneScale, zoneY + Float(point.y) * zoneScale, releaseZ * (1 - Float(point.depth)))
    }

    /// True when a standing figurine (an upright cylinder from `feet`, `height` tall, `radius` wide) stands between
    /// `eye` and `target`, so it would hide the target. Only the part of the sight line in front of the target
    /// counts (a figure behind the ball never hides it).
    public static func blocks(feet: SIMD3<Float>, height: Float = figureHeight, radius: Float = figureRadius,
                              eye: SIMD3<Float>, target: SIMD3<Float>) -> Bool {
        let steps = 48
        let d = target - eye
        let length = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        guard length > 0.001 else { return false }
        // Stop a ball's radius short of the target.
        let end = max(0, 1 - 0.6 / length)
        for i in 1...steps {
            let s = eye + d * (end * Float(i) / Float(steps))
            guard s.y >= feet.y, s.y <= feet.y + height else { continue }
            let dx = s.x - feet.x, dz = s.z - feet.z
            if dx * dx + dz * dz < radius * radius { return true }
        }
        return false
    }

    /// How much bigger to draw the ball at `distance` from the camera, so it never looks smaller than it does at
    /// `nearDistance` (about the plate's distance from the pitch camera), up to `maxBoost` times.
    public static func ballBoost(distance: Float, nearDistance: Float = 13, maxBoost: Float = 2.6) -> Float {
        min(max(distance / nearDistance, 1), maxBoost)
    }
}
