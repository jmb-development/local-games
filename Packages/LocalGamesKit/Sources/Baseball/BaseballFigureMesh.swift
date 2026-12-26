import Foundation
import RealtimeKit
import AppUI
#if canImport(simd)
import simd
#endif

/// Spoon Ball's toy person as meshes: the shared toy figure's meshes (`ToyFigure.models`, RealtimeKit) in Spoon
/// Ball's outfit, a team cap on every player, the Basils' cream band, and the fielder's oven mitt on the glove hand
/// (`SpoonBallOutfit.models(band:glove:)`), counted and checked on Linux (`BaseballFigureMeshTests`); and the team
/// ring under a fielder or runner, one two-colour mesh.
///
/// Spoon Ball's own dress for the shared figure, kept on Spoon Ball's side (as Table Kickabout keeps its own on
/// `KickaboutFigure`), so the shared `ToyFigure` carries nothing game-specific.
public enum SpoonBallOutfit {
    /// Spoon Ball's figure's models: a Basil's with `band`, the oven mitt on `glove`'s forearm (a second model of that
    /// forearm, shown instead of the bare one while the figure fields), and the team cap always.
    public static func models(band: Bool, glove: ToyFigure.Side) -> [ToyFigure.Model] {
        ToyFigure.models(ToyFigure.Outfit(cap: true, band: band, mitt: glove))
    }

    /// `team`'s outfit: the team cap, the band from the team's kit (`SpoonBallPieces.Kind.hasBand`, which the 2D
    /// team style agrees with), and the oven mitt on `glove`'s hand.
    public static func outfit(team: Int, glove: ToyFigure.Side) -> ToyFigure.Outfit {
        ToyFigure.Outfit(cap: true, band: SpoonBallPieces.kind(team: min(max(team, 0), 1)).hasBand, mitt: glove)
    }

    /// What `team`'s people wear: its cap and colours, the Basils' cream band, and the oven mitt on `glove`'s hand.
    public static func kit(team: Int, glove: ToyFigure.Side) -> TinyPersonKit {
        let t = min(max(team, 0), 1)
        return TinyPersonKit(shirt: TeamColor.spoonBall[t].bright, isTeam: true, band: SpoonBallPieces.kind(team: t).hasBand,
                             mitt: glove)
    }

    /// `team`'s palette: the Tomatoes' or the Basils' bright and deep (`TeamColor.spoonBall`), the rest the kit's.
    public static func palette(team: Int) -> ToyFigurePalette {
        let t = min(max(team, 0), 1)
        var palette = ToyFigurePalette(key: "spoonball-figure-" + String(t), team: TeamColor.spoonBall[t])
        // The fielder's mitt: a muted, warm quilted cream (not a stark linen slab) on a cuff in the team's deep, so
        // it reads as part of the kit (the owner: "the oven mitt gloves look clunky").
        palette.linen = mittCream
        palette.cuff = TeamColor.spoonBall[t].deep
        return palette
    }

    /// The fielder's mitt's cream: the kitchen's linen warmed and dulled a little toward raw wood.
    public static let mittCream = KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.22)
}

extension SpoonBallPieces {
    /// The team ring as one flat mesh (one draw): the deep band down the middle of the wider chalk edge, which
    /// shows either side of it. Texture coordinates pick a two-cell palette: the chalk in the left half, the
    /// team's deep colour in the right.
    public static func teamRingMesh(segments: Int = 48) -> SpoonBallFigure.Mesh {
        var m = SpoonBallFigure.Mesh()
        let r = teamRingRadius
        let strips: [(Float, Float, Float)] = [
            (r - teamRingEdge / 2, r - teamRingWidth / 2, teamRingChalkU),
            (r - teamRingWidth / 2, r + teamRingWidth / 2, teamRingDeepU),
            (r + teamRingWidth / 2, r + teamRingEdge / 2, teamRingChalkU),
        ]
        for (inner, outer, u) in strips {
            let base = UInt32(m.positions.count)
            for i in 0...segments {
                let a = 2 * Float.pi * Float(i) / Float(segments)
                let c = cos(a), s = sin(a)
                m.vertex([c * inner, 0, s * inner], [0, 1, 0], [u, 0.5])
                m.vertex([c * outer, 0, s * outer], [0, 1, 0], [u, 0.5])
            }
            for i in 0..<UInt32(segments) {
                let a = base + 2 * i
                m.indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            }
        }
        return m
    }

    /// The team ring's two cells: chalk on the left half of its texture, the team's deep colour on the right.
    public static let teamRingChalkU: Float = 0.25
    public static let teamRingDeepU: Float = 0.75
}
