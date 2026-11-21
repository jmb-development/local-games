import Foundation

/// Spoon Ball's players, as numbers (the 3D builder is `SpoonBallLook.figure`; these stay platform-free so the
/// framing tests can use the real sizes). Every player is the same small toy person (`SpoonBallFigure`, the
/// kitchen games' shared `ToyFigure`): a team
/// cap whose brim shows which way it looks, a torso in the team colour, arms and legs. The two teams read apart
/// by colour and, for colour blindness, by the cream band round the Basils' torso (docs/ART_DIRECTION.md 2d); the
/// Tomatoes are solid. (They used to be Table Kickabout's salt shakers and pepper mills, which never showed
/// which way they faced, how they held the spoon or where the glove was.)
///
/// Every figure stands `pieceHeight` tall (6 units to the top of its cap: a toy against the 27-unit base paths),
/// so on screen a figure looks bigger or smaller only by how near the camera it is.
public enum SpoonBallPieces {
    /// A team's kit: the same figure, the Basils with the cream torso band.
    public enum Kind: Sendable, Equatable, CaseIterable {
        case tomatoes
        case basils

        /// Whether the torso has the cream band (the Basils' non-colour cue).
        public var hasBand: Bool { self == .basils }
    }

    /// Tomatoes (team 0) and Basils (team 1).
    public static func kind(team: Int) -> Kind { team == 1 ? .basils : .tomatoes }

    /// Every figure's height in world units, to the top of its cap: `SpoonBallFigure.height` (6) at the
    /// people's scale (`SpoonBallProportions`).
    public static var pieceHeight: Float { SpoonBallProportions.person(SpoonBallFigure.height) }

    /// The figure's reach round its feet standing (both kits): its shoes, its arms at its sides and the mitt.
    public static func footRadius(_ kind: Kind) -> Float { SpoonBallProportions.person(SpoonBallFigure.standingRadius) }

    /// The top of the figure (its cap), in world units.
    public static func height(_ kind: Kind) -> Float { pieceHeight }

    /// The team ring on the board round every fielder's and runner's feet (not the pitcher, the catcher or the
    /// batter): a band in the team's deep colour on a chalk edge, so from the high field shot a crowd at a base
    /// still splits into teams at a glance. Outside the figure's reach and inside half the distance between any
    /// two fielders' spots.
    public static var teamRingRadius: Float { SpoonBallProportions.person(3.0) }
    public static var teamRingWidth: Float { SpoonBallProportions.person(0.4) }
    public static var teamRingEdge: Float { SpoonBallProportions.person(0.75) }

    /// How high over the surface the team ring's chalk edge and its band stand: clear of every flat layer drawn on
    /// the board and the cloth (`SpoonBallLayers`), so no line shows through a ring. The ring is one mesh
    /// (`teamRingMesh`), edge and band side by side at the band's lift.
    public static let teamRingEdgeLift: Float = 0.10
    public static let teamRingBandLift: Float = 0.12

    /// How far the soft contact shadow under a piece reaches, in foot radii.
    public static let contactShadowScale: Float = 1.45
    /// The widest a fielder's piece spreads on the table round its middle: the team ring's outer edge (the chalk
    /// edge is centred on `teamRingRadius`) or the contact shadow under the widest foot, whichever is further.
    public static var footprint: Float {
        max(teamRingRadius + max(teamRingEdge, teamRingWidth) / 2, contactShadowScale * widestFoot)
    }

    /// The tallest figure and the widest reach (what the cameras are framed against).
    public static var tallest: Float { max(height(.tomatoes), height(.basils)) }
    public static var widestFoot: Float { max(footRadius(.tomatoes), footRadius(.basils)) }

    // MARK: The bases

    /// First, second and third are small dinner plates lying on the board (`KitchenProps.plate`, 26 cm across
    /// and 2.3 cm tall at its rim, drawn at `baseRadius`; home is the big plate the zone stands on): the rim's
    /// radius and its top. No wider than the slices of toast they replace reached at their corners, so the
    /// fielders' team rings stay as clear of them as before.
    public static var baseRadius: Float { SpoonBallProportions.person(3.0) }
    public static var baseRimTop: Float { baseRadius * 2.3 / 13 }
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
