import Foundation
import RealtimeKit

/// How big Spoon Ball's people are against the field: one knob, `figureScale`.
///
/// Everything sized to a person follows it: the toy people themselves (drawn at this scale; their own maths
/// stays in the figure's units, `SpoonBallFigure`), the spoon the batter holds, the fielders' mitts and the
/// catcher's big one, the plates (home and the bases), the team rings, contact shadows and mark tokens, the
/// footprint a piece spreads on the table (`SpoonBallPieces.footprint`), the strike zone (its size, and its
/// height over the batter's feet), the batter's box and where the batter and the catcher stand round the plate,
/// and where the pitcher holds and lets go of the ball (with the pitch's pull, so its flight keeps its shape
/// against the pitcher). It never changes a rule: the field itself (base paths, fielders' spots, the wall and how far inside
/// it a fielder stays, `Baseball.wallClearance`, which the footprint must fit inside), the tomato, the timing and
/// the host's judging do not follow it, and the zone stays normalised.
///
/// Every length here is written at today's size (1.0) and scaled through `person`, `above` or `about`, which give
/// exactly the written value at 1.0. The people stand at 0.4 (a base path about 11 figure-heights, as on a real
/// field), the size the camera is designed for (`SpoonBallFraming.toyShare`); 1.0 with the zone as designed
/// (`zoneFit` 0) is the look the game was built with, kept exact.
public enum SpoonBallProportions {
    /// The knob: how big the people are, 1.0 being the size they were designed at (6 units to the cap).
    public static let figureScale: Float = 0.4

    /// Tests only: try the geometry at another scale (nil: `figureScale`). A plain global, so it is not safe for
    /// tests running in parallel (Swift Testing's default): only XCTest's serial runs may set it, and each sets it
    /// back to nil when done.
    nonisolated(unsafe) static var trying: Float?

    /// The scale in force.
    public static var figure: Float { trying ?? figureScale }

    /// The second knob: how far the drawn strike zone is fitted to the batter's own body, from the zone it was
    /// designed with (0: 4.6 above the feet, 3 each way, so hip to well over the cap on a 6-tall batter) to knees to
    /// chest (1, `SpoonBallFraming.fittedZone`). Aims, rings and pitches stay in zone units and everything drawn in
    /// the zone's own terms (the tomato, the cutter's band, the rings) goes with it, so it
    /// changes drawing only, never a rule. Fitted, as the camera's toy-scale shots are designed for.
    public static let zoneFit: Float = 1

    /// Tests only: try another fit (nil: `zoneFit`). Not safe for parallel tests either (see `trying`).
    nonisolated(unsafe) static var tryingZoneFit: Float?

    /// The fit in force.
    public static var fit: Float { tryingZoneFit ?? zoneFit }

    /// A length sized to a person, written at today's size.
    public static func person(_ length: Float) -> Float { length * figure }
    public static func person(_ v: SIMD2<Float>) -> SIMD2<Float> { v * figure }
    public static func person(_ v: SIMD3<Float>) -> SIMD3<Float> { v * figure }

    /// A height written at today's size over `surface`, the top of what the person stands on: the gap scales,
    /// the surface does not.
    public static func above(_ surface: Float, _ height: Float) -> Float { height * figure + surface * (1 - figure) }

    /// A point written at today's size, scaled about `anchor` (the spot the person stands on).
    public static func about(_ anchor: SIMD3<Float>, _ point: SIMD3<Float>) -> SIMD3<Float> {
        point * figure + anchor * (1 - figure)
    }
    public static func about(_ anchor: SIMD3<Double>, _ point: SIMD3<Double>) -> SIMD3<Double> {
        let k = Double(figure)
        return point * k + anchor * (1 - k)
    }
}
