import Foundation

/// The two families of table pieces Table Kickabout's teams play with, as numbers (the 3D builder is
/// `FootballLook.piece(team:)`; these stay platform-free so the tests can check them): Mint plays with salt
/// shakers, short and round with a domed steel cap, and Mustard with pepper mills, taller with a turned waist, a
/// cream band, a wooden cap and knob, and a crank. The two read apart by silhouette before colour.
///
/// Nothing on a piece is a face. Its front (local +X, the way it faces) shows three ways that are honest to the
/// object: the salt cap's pouring spout or the mill's crank handle sticking out forward (seen side-on), and a cream
/// chevron painted on the front of the body (seen when the piece faces the camera).
///
/// Units are scene units (about a centimetre of table; the rules' `figureRadius` is 15). The profiles are
/// (radius, height) points for `KitchenMeshes.lathe`, standing on y = 0.
///
/// Sizes against the old peg figurine (base radius 14, 43 tall) and the camera: the salt is 36 tall on a 14.4
/// footprint, the mill 47 tall on 14 (its crank reaches 16 forward, up at the cap, clear of the ball). The
/// broadcast camera (`Football3DScene`: eye 330 up and 470 back from the middle, 34 degrees vertical field of
/// view) puts a centre-court piece about 574 units away, so on the smallest landscape phone (375 pt tall) one
/// unit is 375 / (2 x 574 x tan 17 degrees) = 1.07 pt there (1.37 pt on the near touchline, 0.85 pt on the far
/// one). Seen 35 degrees down, a piece shows height x cos 35 plus footprint x sin 35: the salt about 36 x 0.82 +
/// 29 x 0.57 = 46 units, 49 pt at centre court (41 pt at the far touchline), the mill 47 x 0.82 + 28 x 0.57 = 55
/// units, 59 pt (47 pt): both comfortably over the 32 pt silhouette rule, and the spout and crank (3 to 5 units
/// past the cap, 4 to 6 pt) show which way each one faces.
public enum FootballPieces {
    /// Which piece a team plays with.
    public enum Kind: Sendable, Equatable {
        case saltShaker
        case pepperMill
    }

    /// Mint (team 0) plays salt shakers, Mustard (team 1) pepper mills.
    public static func kind(team: Int) -> Kind { team == 1 ? .pepperMill : .saltShaker }

    /// The widest point of the foot (what the piece tips on, and what the contact shadow and the player's ring
    /// are sized against).
    public static func footRadius(_ kind: Kind) -> Float { kind == .saltShaker ? 14.4 : 14.0 }

    /// The top of the piece (the cap's dome, or the mill's knob).
    public static func height(_ kind: Kind) -> Float {
        let profile = kind == .saltShaker ? saltCap : millCap
        return profile.map(\.y).max() ?? 0
    }

    /// Where the tip of "this is you" pointer floats (above the top, the stride's hop and a lean), and the dizzy
    /// stars' ring.
    public static func pointerTip(_ kind: Kind) -> Float { height(kind) + 8 }
    public static func starsHeight(_ kind: Kind) -> Float { height(kind) + 5 }

    // MARK: Salt shaker (Mint)

    /// The foot ring, in the team's deep colour: a low rounded plinth with a small lip.
    public static let saltFoot: [SIMD2<Float>] = [[0, 0], [12.6, 0], [14.0, 0.6], [14.4, 1.8], [14.4, 3.4], [13.6, 3.9],
                                                  [0, 3.9]]
    /// The body, glazed ceramic in the team colour: a squat round barrel, widest low down, drawing in to the cap.
    public static let saltBody: [SIMD2<Float>] = [[0, 3.6], [14.1, 3.6], [14.3, 6.5], [14.1, 11], [13.5, 15.5],
                                                  [12.4, 19.5], [11.2, 22.5], [10.5, 24.5], [0, 24.5]]
    /// The steel cap: a collar over the body's neck, then a dome.
    public static let saltCap: [SIMD2<Float>] = [[10.1, 23.2], [11.1, 23.8], [11.2, 25.8], [11.2, 27.4], [10.7, 28.6],
                                                 [9.6, 30.8], [7.8, 33.2], [5.4, 35], [2.7, 36], [0, 36.3]]
    /// The pouring spout on the cap's front shoulder: a steel tube `length` long and `radius` round, centred at
    /// `centre` (x forward, y up) and tilted `tilt` radians up from the horizontal.
    public static let saltSpout = (centre: SIMD2<Float>(11.6, 32.2), length: Float(8), radius: Float(2), tilt: Float(0.61))
    /// The rosette of holes in the dome: one on top and five round it, this far out and this high.
    public static let saltHoles = (ring: Float(4.2), ringHeight: Float(35.4), radius: Float(1.2), count: 5)

    // MARK: Pepper mill (Mustard)

    /// The foot, in the team's deep colour.
    public static let millFoot: [SIMD2<Float>] = [[0, 0], [12.4, 0], [13.6, 0.6], [14.0, 1.8], [14.0, 3.6], [13.4, 4.2],
                                                  [0, 4.2]]
    /// The body, painted turned wood in the team colour: a base bulb, a narrow waist, a fuller shoulder.
    public static let millBody: [SIMD2<Float>] = [[0, 3.8], [13.4, 3.8], [13.6, 5.5], [13.0, 7.5], [11.6, 9.5],
                                                  [10.2, 12], [9.2, 15], [8.8, 18], [9.0, 21], [9.8, 24], [11.0, 27],
                                                  [11.8, 29.5], [12.0, 31.5], [11.6, 33.2], [10.6, 34.2], [0, 34.2]]
    /// The cream band round the shoulder (Mustard's non-colour team cue), standing just proud of the body.
    public static let millBand: [SIMD2<Float>] = [[10.4, 25.9], [11.15, 26.2], [11.95, 28.5], [12.3, 30.5], [12.0, 31.5]]
    /// The light wooden cap and its turned knob.
    public static let millCap: [SIMD2<Float>] = [[0, 34.0], [10.2, 34.0], [10.8, 34.6], [10.9, 36.4], [10.2, 37.4],
                                                 [7.0, 38.2], [4.2, 38.6], [3.0, 39.2], [2.6, 40.4], [3.6, 41.8],
                                                 [4.6, 43.6], [4.7, 45.0], [4.0, 46.4], [2.4, 47.2], [0, 47.4]]
    /// The crank: a steel arm from the knob's neck out over the front (x from 0 to `reach`, `height` up) and a
    /// small upright wooden handle at its end.
    public static let millCrank = (reach: Float(16.5), height: Float(39.8), thickness: Float(2.6), width: Float(3.6),
                                   handleRadius: Float(2.3), handleHeight: Float(5.6))

    // MARK: The painted chevron

    /// A cream chevron (an upward point, two short bars) on the front of the body: apex height, the surface's
    /// radius there, and each bar's length and thickness.
    public static func chevron(_ kind: Kind) -> (apex: Float, surface: Float, bar: Float, thickness: Float) {
        kind == .saltShaker ? (15, 13.8, 8, 2.6) : (21.5, 9.0, 6.4, 2.3)
    }

    /// The radius of a lathe profile at height `y` (its outer wall, linearly interpolated), for checks.
    public static func radius(of profile: [SIMD2<Float>], at y: Float) -> Float? {
        for i in 1..<profile.count {
            let a = profile[i - 1], b = profile[i]
            guard a.x > 0, b.x > 0, a.y != b.y else { continue }
            if y >= min(a.y, b.y), y <= max(a.y, b.y) {
                return a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y)
            }
        }
        return nil
    }
}
