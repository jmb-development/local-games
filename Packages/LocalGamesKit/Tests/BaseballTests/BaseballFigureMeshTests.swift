import XCTest
import GameCore
import RealtimeKit
import AppUI
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// What Spoon Ball puts on and under its people: the two teams' kits, and the team ring as one two-colour mesh.
final class BaseballFigureMeshTests: XCTestCase {
    typealias Fig = SpoonBallFigure
    typealias P = SpoonBallPieces

    // MARK: Telling the teams apart

    /// The two teams read apart by colour and, for colour blindness, by the Basils' cream band: only the Basils wear it
    /// (the kit and the 2D team style agree). The fielder's oven mitt is on the glove hand.
    func testTheTeamsReadApart() {
        for team in 0...1 {
            let kind = P.kind(team: team)
            XCTAssertEqual(TeamColor.spoonBall[team].hasCreamBand, kind.hasBand, "team \(team)")
            for glove in [Fig.Side.left, .right] {
                let kit = SpoonBallOutfit.kit(team: team, glove: glove)
                XCTAssertTrue(kit.isTeam)
                XCTAssertEqual(kit.band, kind == .basils)
                XCTAssertEqual(kit.shirt, TeamColor.spoonBall[team].bright)
                XCTAssertEqual(kit.mitt, glove)
            }
        }
        XCTAssertEqual(P.Kind.allCases.filter(\.hasBand), [.basils])
    }

    /// The contact shadow shows round the feet, and it and the team ring are inside the footprint that has to fit inside
    /// the wall clearance, so nothing of a fielder standing at the wall pokes through it.
    func testTheShadowAndRingAreInsideTheFootprint() {
        // The person drawn, standing in the team cap, against the piece's sizes brought into the figure's own units.
        let broad = AvatarLook(head: 3, build: 2, shape: 2)
        let model = TinyPerson.model(.init(broad, teamCap: true, band: true), .game)
        let reach = model.posed(TinyPerson.standing).positions.map { simd_length(SIMD2($0.x, $0.z)) }.max() ?? 99
        for kind in P.Kind.allCases {
            XCTAssertLessThan(reach + 0.3, P.contactShadowScale * P.footRadius(kind) / SpoonBallProportions.figure,
                              "the shadow shows round the whole person")
            XCTAssertLessThanOrEqual(P.contactShadowScale * P.footRadius(kind), P.footprint)
        }
        XCTAssertGreaterThanOrEqual(P.contactShadowScale, 1.3)
        XCTAssertLessThanOrEqual(P.contactShadowScale, 1.5)
        XCTAssertLessThanOrEqual(P.teamRingRadius + P.teamRingEdge / 2, P.footprint + 1e-4)
    }

    // MARK: The team ring

    /// The team ring is one mesh in two colours: the deep band between two strips of the chalk edge, where the two
    /// separate rings were, inside the piece's footprint.
    func testTheTeamRingIsOneMeshInTwoColours() {
        let m = P.teamRingMesh()
        XCTAssertEqual(Set(m.uvs.map(\.x)), [P.teamRingChalkU, P.teamRingDeepU])
        var deep: (Float, Float) = (99, 0), chalk: (Float, Float) = (99, 0)
        for (p, uv) in zip(m.positions, m.uvs) {
            XCTAssertEqual(p.y, 0)
            let r = simd_length(SIMD2(p.x, p.z))
            if uv.x == P.teamRingDeepU {
                deep = (min(deep.0, r), max(deep.1, r))
            } else {
                chalk = (min(chalk.0, r), max(chalk.1, r))
            }
        }
        XCTAssertEqual(deep.0, P.teamRingRadius - P.teamRingWidth / 2, accuracy: 1e-4)
        XCTAssertEqual(deep.1, P.teamRingRadius + P.teamRingWidth / 2, accuracy: 1e-4)
        XCTAssertEqual(chalk.0, P.teamRingRadius - P.teamRingEdge / 2, accuracy: 1e-4)
        XCTAssertEqual(chalk.1, P.teamRingRadius + P.teamRingEdge / 2, accuracy: 1e-4)
        XCTAssertLessThanOrEqual(chalk.1, P.footprint + 1e-4)
        for t in 0..<m.triangles {
            let a = m.positions[Int(m.indices[3 * t])], b = m.positions[Int(m.indices[3 * t + 1])]
            let c = m.positions[Int(m.indices[3 * t + 2])]
            XCTAssertGreaterThan(simd_cross(b - a, c - a).y, 0, "faces up")
        }
    }
}
