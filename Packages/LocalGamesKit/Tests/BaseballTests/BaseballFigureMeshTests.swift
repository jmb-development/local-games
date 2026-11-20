import XCTest
import RealtimeKit
import AppUI
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// What the scene draws for a toy person (`SpoonBallFigure.models` and `mesh`): ten meshes a figure in one
/// palette material, two of them casting shadows; the meshes the same size as the figure's numbers, closed and
/// facing out, each part in its own colour; and the team ring as one two-colour mesh.
final class BaseballFigureMeshTests: XCTestCase {
    typealias Fig = SpoonBallFigure
    typealias P = SpoonBallPieces

    /// Every look a figure is built in: both teams, the mitt on either hand.
    private var looks: [(band: Bool, glove: Fig.Side)] {
        [(false, .left), (false, .right), (true, .left), (true, .right)]
    }

    /// The joints `SpoonBallFigureRig` turns.
    private let joints: Set<String> = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                       "thighLeft", "shinLeft", "thighRight", "shinRight"]

    private func joint(_ name: String, in pose: Fig.Pose) -> Fig.Joint {
        switch name {
        case "chest": return pose.chest
        case "head": return pose.head
        case "upperLeft": return pose.upperLeft
        case "foreLeft": return pose.foreLeft
        case "upperRight": return pose.upperRight
        case "foreRight": return pose.foreRight
        case "thighLeft": return pose.thighLeft
        case "shinLeft": return pose.shinLeft
        case "thighRight": return pose.thighRight
        default: return pose.shinRight
        }
    }

    // MARK: Draws

    /// A figure is ten draws whether or not it wears the mitt (one mesh on each joint; the glove forearm's two
    /// meshes take turns), and only the chest and the head cast shadows. With its contact shadow and team ring a
    /// fielder or runner is twelve, the pitcher, the catcher and the batter eleven.
    func testAFigureIsTenDrawsAndTwoShadows() {
        for look in looks {
            let models = Fig.models(band: look.band, glove: look.glove)
            XCTAssertEqual(Fig.drawn(models, mitt: true), 10)
            XCTAssertEqual(Fig.drawn(models, mitt: false), 10)
            XCTAssertEqual(models.count, 11, "the glove forearm with and without the mitt")
            XCTAssertEqual(Set(models.filter(\.castsShadow).map(\.joint)), ["chest", "head"])
            XCTAssertEqual(Set(models.map(\.joint)), joints)
            for mitt in [false, true] {
                let shown = models.filter { $0.showing == .always || $0.showing == (mitt ? .mitt : .bare) }
                XCTAssertEqual(Set(shown.map(\.joint)).count, shown.count, "one mesh a joint")
            }
            // The mitt is on the glove forearm, and only there.
            let mitts = models.filter { $0.parts.contains { $0.swatch == .linen } }
            XCTAssertEqual(mitts.map(\.joint), [look.glove == .left ? "foreLeft" : "foreRight"])
            XCTAssertEqual(mitts.first?.showing, .mitt)
        }
        // And cheap to draw: a few thousand triangles a figure.
        let triangles = Fig.models(band: true, glove: .left).filter { $0.showing != .bare }
            .reduce(0) { $0 + Fig.mesh($1).triangles }
        XCTAssertLessThan(triangles, 6000)
        let ringed = 10 + 1 + 1
        let scene = 7 * ringed + 2 * 11 + 11 + 3 * ringed
        XCTAssertEqual(scene, 153, "every figure on the table with the bases loaded")
    }

    // MARK: Shape

    /// The meshes are the figure's numbers: standing, the cap's top is 6 up and the soles on the table, and every
    /// part's colour cell is sampled at its middle.
    func testTheMeshesStandSixTallOnTheTable() {
        let standing = Fig.standing
        for look in looks {
            var top: Float = -1, bottom: Float = 99
            for model in Fig.models(band: look.band, glove: look.glove) where model.showing != .bare {
                let mesh = Fig.mesh(model)
                let j = joint(model.joint, in: standing)
                for p in mesh.positions {
                    let y = j.point(p).y
                    top = max(top, y)
                    bottom = min(bottom, y)
                }
                for uv in mesh.uvs {
                    let swatch = Fig.swatch(u: uv.x)
                    XCTAssertNotNil(swatch)
                    if let swatch { XCTAssertEqual(uv.x, Fig.paletteU(swatch), accuracy: 1e-6) }
                }
            }
            XCTAssertEqual(top, Fig.height, accuracy: 0.02)
            XCTAssertEqual(bottom, 0, accuracy: 0.03)
        }
    }

    /// Every triangle faces out (its winding agrees with its normals), every normal is a unit, every index is in
    /// range: no part shows its inside or goes dark.
    func testEveryTriangleFacesOut() {
        var models = Fig.models(band: true, glove: .left)
        models += Fig.models(band: false, glove: .right)
        for model in models {
            let m = Fig.mesh(model)
            XCTAssertEqual(m.positions.count, m.normals.count)
            XCTAssertEqual(m.positions.count, m.uvs.count)
            XCTAssertEqual(m.indices.count % 3, 0)
            XCTAssertTrue(m.indices.allSatisfy { Int($0) < m.positions.count })
            for n in m.normals { XCTAssertEqual(simd_length(n), 1, accuracy: 1e-4) }
            var faced = 0, wrong = 0
            for t in 0..<m.triangles {
                let a = Int(m.indices[3 * t]), b = Int(m.indices[3 * t + 1]), c = Int(m.indices[3 * t + 2])
                let n = simd_cross(m.positions[b] - m.positions[a], m.positions[c] - m.positions[a])
                guard simd_length(n) > 1e-7 else { continue }
                faced += 1
                if simd_dot(n, m.normals[a] + m.normals[b] + m.normals[c]) <= 0 { wrong += 1 }
            }
            XCTAssertGreaterThan(faced, 0, model.name)
            XCTAssertEqual(wrong, 0, "\(model.name): \(wrong) of \(faced) triangles face in")
        }
    }

    /// A part's mesh reaches as far as its shape: a ball to its half-sizes, a rounded box to its corners' arcs.
    func testThePartsAreTheirSize() {
        for model in Fig.models(band: true, glove: .left) {
            for part in model.parts {
                var one = model
                one.parts = [part]
                let m = Fig.mesh(one)
                var lo = SIMD3<Float>(repeating: 99), hi = SIMD3<Float>(repeating: -99)
                for p in m.positions {
                    let local = part.turn.conjugate.act(p - part.centre)
                    lo = SIMD3(min(lo.x, local.x), min(lo.y, local.y), min(lo.z, local.z))
                    hi = SIMD3(max(hi.x, local.x), max(hi.y, local.y), max(hi.z, local.z))
                }
                for k in 0..<3 {
                    XCTAssertEqual(hi[k], part.half[k], accuracy: 0.002, "\(part.name) \(k)")
                    XCTAssertEqual(lo[k], -part.half[k], accuracy: 0.002, "\(part.name) \(k)")
                }
            }
        }
    }

    /// Standing, the figure's body, arms and mitt are inside its foot radius (the mitt's edge at most 0.1 past,
    /// as `BaseballFigureTests` allows), and only the cap's brim reaches further, still well inside the contact
    /// shadow (the kit's 1.3 to 1.5 times the foot radius); the shadow and the team ring are inside the footprint
    /// that has to fit inside the wall clearance, so nothing of a fielder standing at the wall pokes through it.
    func testTheFigureAndItsShadowAreInsideTheFootprint() {
        let standing = Fig.standing
        var body: Float = 0, head: Float = 0
        for look in looks {
            for model in Fig.models(band: look.band, glove: look.glove) where model.showing != .bare {
                let j = joint(model.joint, in: standing)
                for p in Fig.mesh(model).positions {
                    let w = j.point(p)
                    let r = simd_length(SIMD2(w.x, w.z))
                    if model.joint == "head" { head = max(head, r) } else { body = max(body, r) }
                }
            }
        }
        // The mesh is in the figure's own units: the piece's world radii brought into them (divided by the
        // people's scale, exactly 1 today).
        let k = SpoonBallProportions.figure
        for kind in P.Kind.allCases {
            XCTAssertLessThanOrEqual(body, P.footRadius(kind) / k + 0.1, "the body, arms and mitt round the feet")
            let shadow = P.contactShadowScale * P.footRadius(kind)
            XCTAssertGreaterThan(shadow / k, max(body, head) + 0.5, "the shadow shows round the whole figure")
            XCTAssertLessThanOrEqual(shadow, P.footprint)
        }
        XCTAssertGreaterThanOrEqual(P.contactShadowScale, 1.3)
        XCTAssertLessThanOrEqual(P.contactShadowScale, 1.5)
        XCTAssertLessThanOrEqual(P.teamRingRadius + P.teamRingEdge / 2, P.footprint + 1e-4)
    }

    // MARK: Telling the teams apart

    /// The two teams read apart by colour and, for colour blindness, by the Basils' cream band: only the Basils
    /// wear it (the kit the builder paints from and the 2D team style agree), it is a real stripe (at least 6% of
    /// the figure's height, standing out past the torso all round), and from the front most of a figure is its
    /// team's colour (team paint or deep: at least 45% of its silhouette, band and all).
    func testTheTeamsReadApart() {
        for team in 0...1 {
            let kind = P.kind(team: team)
            XCTAssertEqual(TeamColor.spoonBall[team].hasCreamBand, kind.hasBand, "team \(team)")
            let parts = Fig.models(band: kind.hasBand, glove: .left).flatMap(\.parts)
            XCTAssertEqual(parts.contains { $0.swatch == .cream }, kind == .basils)
        }
        XCTAssertEqual(P.Kind.allCases.filter(\.hasBand), [.basils])

        let chest = Fig.models(band: true, glove: .left).first { $0.joint == "chest" }?.parts ?? []
        guard let band = chest.first(where: { $0.name == "band" }), let torso = chest.first(where: { $0.name == "torso" })
        else { return XCTFail("the Basils' chest has a torso and a band") }
        XCTAssertGreaterThanOrEqual(band.half.y * 2, Fig.height * 0.06)
        XCTAssertGreaterThan(band.half.x, torso.half.x + 0.03, "proud of the torso front and back")
        XCTAssertGreaterThan(band.half.z, torso.half.z + 0.03, "proud of the torso at the sides")

        for team in 0...1 {
            let shares = frontSilhouette(band: P.kind(team: team).hasBand)
            let teamColour = (shares[.paint] ?? 0) + (shares[.deep] ?? 0)
            XCTAssertGreaterThanOrEqual(teamColour, 0.45, "team \(team): \(shares)")
            if team == 1 { XCTAssertGreaterThan(shares[.cream] ?? 0, 0.03, "the band shows from the front") }
        }
    }

    /// What share of a standing figure seen from straight in front (looking along its -X) each colour covers: its
    /// fielding meshes' triangles drawn nearest first into a grid a twentieth of a unit square.
    private func frontSilhouette(band: Bool) -> [Fig.Swatch: Float] {
        let cell: Float = 0.05
        let across = Int(6 / cell), up = Int(6.4 / cell)
        var depth = [Float](repeating: -.infinity, count: across * up)
        var colour = [Fig.Swatch?](repeating: nil, count: across * up)
        let standing = Fig.standing
        for model in Fig.models(band: band, glove: .left) where model.showing != .bare {
            let mesh = Fig.mesh(model)
            let j = joint(model.joint, in: standing)
            let points = mesh.positions.map { j.point($0) }
            for t in 0..<mesh.triangles {
                let ia = Int(mesh.indices[3 * t]), ib = Int(mesh.indices[3 * t + 1]), ic = Int(mesh.indices[3 * t + 2])
                let a = points[ia], b = points[ib], c = points[ic]
                let swatch = Fig.swatch(u: mesh.uvs[ia].x)
                // Screen: z across (from -3), y up; depth x (nearer the viewer in front is larger).
                let pa = SIMD2(a.z + 3, a.y), pb = SIMD2(b.z + 3, b.y), pc = SIMD2(c.z + 3, c.y)
                let area = (pb.x - pa.x) * (pc.y - pa.y) - (pc.x - pa.x) * (pb.y - pa.y)
                guard abs(area) > 1e-9 else { continue }
                let x0 = max(Int(min(pa.x, pb.x, pc.x) / cell), 0), x1 = min(Int(max(pa.x, pb.x, pc.x) / cell), across - 1)
                let y0 = max(Int(min(pa.y, pb.y, pc.y) / cell), 0), y1 = min(Int(max(pa.y, pb.y, pc.y) / cell), up - 1)
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 {
                    for x in x0...x1 {
                        let q = SIMD2((Float(x) + 0.5) * cell, (Float(y) + 0.5) * cell)
                        let wa = ((pb.x - q.x) * (pc.y - q.y) - (pc.x - q.x) * (pb.y - q.y)) / area
                        let wb = ((pc.x - q.x) * (pa.y - q.y) - (pa.x - q.x) * (pc.y - q.y)) / area
                        let wc = 1 - wa - wb
                        guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                        let d = wa * a.x + wb * b.x + wc * c.x
                        let k = y * across + x
                        if d > depth[k] {
                            depth[k] = d
                            colour[k] = swatch
                        }
                    }
                }
            }
        }
        let covered = colour.compactMap { $0 }
        var shares: [Fig.Swatch: Float] = [:]
        for swatch in covered { shares[swatch, default: 0] += 1 / Float(covered.count) }
        return shares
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
