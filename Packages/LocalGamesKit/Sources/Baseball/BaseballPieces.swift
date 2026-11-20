import Foundation

/// Spoon Ball's table pieces, as numbers (the 3D builder is `SpoonBallLook.piece`; these stay platform-free so the
/// framing tests can use the real sizes). The same two families as Table Kickabout (`FootballPieces`, whose
/// profiles these copy, so the two games' pieces match): the Tomatoes play with salt shakers, short and round with
/// a domed steel cap and a pouring spout, and the Basils with pepper mills, taller with a turned waist, the cream
/// band (the Basils' non-colour cue), a wooden cap and knob and a crank. They read apart by silhouette before
/// colour. Nothing on a piece is a face: its front (local +X) shows as the spout or the crank sticking out, and a
/// cream chevron painted on the body.
///
/// The profiles are (radius, height) points in Kickabout units, standing on y = 0; `scale(_:)` turns them into
/// Spoon Ball's world units. Both pieces stand the same `height` (6 units: a toy against the 27-unit base paths,
/// its foot under a fifth of the way between bases), so on screen a piece looks bigger or smaller only by how
/// near the camera it is, never because one team's pieces are taller: the salt at 0.165 on a 2.4 foot, the
/// slimmer mill at 0.127 on a 1.8 foot. They still read apart by silhouette: the salt squat and round, the mill
/// slim with a waist, a band and a crank.
public enum SpoonBallPieces {
    /// Which piece a team plays with.
    public enum Kind: Sendable, Equatable {
        case saltShaker
        case pepperMill
    }

    /// Tomatoes (team 0) play salt shakers, Basils (team 1) pepper mills.
    public static func kind(team: Int) -> Kind { team == 1 ? .pepperMill : .saltShaker }

    /// Every piece's height in world units (both kinds).
    public static let pieceHeight: Float = 6.0

    /// The profile's top (Kickabout units).
    private static func profileTop(_ kind: Kind) -> Float {
        (kind == .saltShaker ? saltCap : millCap).map(\.y).max() ?? 1
    }

    /// World units per Kickabout unit for `kind` (so both stand `pieceHeight` tall).
    public static func scale(_ kind: Kind) -> Float { pieceHeight / profileTop(kind) }

    /// The widest point of the foot, in world units.
    public static func footRadius(_ kind: Kind) -> Float { (kind == .saltShaker ? 14.4 : 14.0) * scale(kind) }

    /// The top of the piece (the salt's dome or the mill's knob), in world units.
    public static func height(_ kind: Kind) -> Float { profileTop(kind) * scale(kind) }

    /// The team ring on the board round every fielder's and runner's foot (not the pitcher, the catcher or the
    /// batter): a band in the team's deep colour on a chalk edge, so from the high field shot a crowd at a base
    /// still splits into teams at a glance, by colour on top of the salt-or-mill silhouette. One size for both
    /// pieces, outside the wider (salt) foot and inside half the distance between any two fielders' spots.
    public static let teamRingRadius: Float = 3.0
    public static let teamRingWidth: Float = 0.4
    public static let teamRingEdge: Float = 0.75

    /// How high over the surface a piece stands on the team ring's chalk edge and its band: clear of every flat
    /// layer drawn on the board and the cloth (`SpoonBallLayers`), so no line shows through a ring.
    public static let teamRingEdgeLift: Float = 0.10
    public static let teamRingBandLift: Float = 0.12

    /// How far the soft contact shadow under a piece reaches, in foot radii.
    public static let contactShadowScale: Float = 1.45
    /// The widest a fielder's piece spreads on the table round its middle: the team ring's outer edge (the chalk
    /// edge is centred on `teamRingRadius`) or the contact shadow under the widest foot, whichever is further.
    public static var footprint: Float {
        max(teamRingRadius + max(teamRingEdge, teamRingWidth) / 2, contactShadowScale * widestFoot)
    }

    /// The tallest piece and the widest foot (what the cameras are framed against).
    public static var tallest: Float { max(height(.saltShaker), height(.pepperMill)) }
    public static var widestFoot: Float { max(footRadius(.saltShaker), footRadius(.pepperMill)) }

    // MARK: Salt shaker (Tomatoes)

    /// The foot ring, in the team's deep colour.
    public static let saltFoot: [SIMD2<Float>] = [[0, 0], [12.6, 0], [14.0, 0.6], [14.4, 1.8], [14.4, 3.4], [13.6, 3.9],
                                                  [0, 3.9]]
    /// The body, glazed ceramic in the team colour: a squat round barrel, widest low down, drawing in to the cap.
    public static let saltBody: [SIMD2<Float>] = [[0, 3.6], [14.1, 3.6], [14.3, 6.5], [14.1, 11], [13.5, 15.5],
                                                  [12.4, 19.5], [11.2, 22.5], [10.5, 24.5], [0, 24.5]]
    /// The steel cap: a collar over the body's neck, then a dome.
    public static let saltCap: [SIMD2<Float>] = [[10.1, 23.2], [11.1, 23.8], [11.2, 25.8], [11.2, 27.4], [10.7, 28.6],
                                                 [9.6, 30.8], [7.8, 33.2], [5.4, 35], [2.7, 36], [0, 36.3]]
    /// The pouring spout on the cap's front shoulder (centre, length, radius, tilt up from the horizontal).
    public static let saltSpout = (centre: SIMD2<Float>(11.6, 32.2), length: Float(8), radius: Float(2), tilt: Float(0.61))
    /// The rosette of holes in the dome: one on top and five round it (one dead ahead, so no pair reads as eyes).
    public static let saltHoles = (ring: Float(4.2), ringHeight: Float(35.4), radius: Float(1.2), count: 5)

    // MARK: Pepper mill (Basils)

    /// The foot, in the team's deep colour.
    public static let millFoot: [SIMD2<Float>] = [[0, 0], [12.4, 0], [13.6, 0.6], [14.0, 1.8], [14.0, 3.6], [13.4, 4.2],
                                                  [0, 4.2]]
    /// The body, painted turned wood in the team colour: a base bulb, a narrow waist, a fuller shoulder.
    public static let millBody: [SIMD2<Float>] = [[0, 3.8], [13.4, 3.8], [13.6, 5.5], [13.0, 7.5], [11.6, 9.5],
                                                  [10.2, 12], [9.2, 15], [8.8, 18], [9.0, 21], [9.8, 24], [11.0, 27],
                                                  [11.8, 29.5], [12.0, 31.5], [11.6, 33.2], [10.6, 34.2], [0, 34.2]]
    /// The cream band round the shoulder, standing just proud of the body.
    public static let millBand: [SIMD2<Float>] = [[10.4, 25.9], [11.15, 26.2], [11.95, 28.5], [12.3, 30.5], [12.0, 31.5]]
    /// The light wooden cap and its turned knob.
    public static let millCap: [SIMD2<Float>] = [[0, 34.0], [10.2, 34.0], [10.8, 34.6], [10.9, 36.4], [10.2, 37.4],
                                                 [7.0, 38.2], [4.2, 38.6], [3.0, 39.2], [2.6, 40.4], [3.6, 41.8],
                                                 [4.6, 43.6], [4.7, 45.0], [4.0, 46.4], [2.4, 47.2], [0, 47.4]]
    /// The crank: a steel arm from the knob's neck out over the front and a small upright wooden handle.
    public static let millCrank = (reach: Float(16.5), height: Float(39.8), thickness: Float(2.6), width: Float(3.6),
                                   handleRadius: Float(2.3), handleHeight: Float(5.6))

    // MARK: The painted chevron

    /// A cream chevron on the front of the body: apex height, the surface's radius there, each bar's length and
    /// thickness (Kickabout units).
    public static func chevron(_ kind: Kind) -> (apex: Float, surface: Float, bar: Float, thickness: Float) {
        kind == .saltShaker ? (15, 13.8, 8, 2.6) : (21.5, 9.0, 6.4, 2.3)
    }

    /// The body's radius at world height `y` above the foot (for where the batter's hands go), or nil above it.
    public static func bodyRadius(_ kind: Kind, at y: Float) -> Float? {
        let profile = kind == .saltShaker ? saltBody : millBody
        let s = scale(kind)
        let h = y / s
        for i in 1..<profile.count {
            let a = profile[i - 1], b = profile[i]
            guard a.x > 0, b.x > 0, a.y != b.y, h >= min(a.y, b.y), h <= max(a.y, b.y) else { continue }
            return (a.x + (b.x - a.x) * (h - a.y) / (b.y - a.y)) * s
        }
        return nil
    }
}

/// The flat layers drawn on the board and the cloth, as heights over the surface they lie on (the bread board's
/// top or the placemat's): each line is a box `thickness` tall, centred at its lift. The team rings stand above
/// all of them (`SpoonBallPieces.teamRingEdgeLift`), so two coplanar faces never fight over the same pixels.
public enum SpoonBallLayers {
    /// Every flour or tape line's thickness.
    public static let thickness: Float = 0.04
    /// The juice groove (centred on the board's top, so it is half sunk).
    public static let groove: Float = 0
    /// The flour lines on the board: the baselines, the batter's box, the foul lines across the board.
    public static let flour: Float = 0.03
    /// The foul-line tape on the cloth (its hem band) and the chalk stripe on it.
    public static let hem: Float = 0.03
    public static let stripe: Float = 0.05
    /// The top of a layer at `lift`.
    public static func top(_ lift: Float) -> Float { lift + thickness / 2 }
    /// Every layer, lowest first.
    public static let all: [Float] = [groove, flour, hem, stripe]
}
