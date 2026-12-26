import Foundation
import RealtimeKit
import AppUI
#if canImport(simd)
import simd
#endif

/// Spoon Ball's own dress for the shared people (as Table Kickabout keeps its own on `KickaboutFigure`), and the team
/// ring under a fielder or runner, one two-colour mesh.
public enum SpoonBallOutfit {
    /// What `team`'s people wear: its cap and colours, the Basils' cream band, and the oven mitt on `glove`'s hand.
    public static func kit(team: Int, glove: ToyFigure.Side) -> TinyPersonKit {
        let t = min(max(team, 0), 1)
        return TinyPersonKit(shirt: TeamColor.spoonBall[t].bright, isTeam: true, band: SpoonBallPieces.kind(team: t).hasBand,
                             mitt: glove)
    }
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
