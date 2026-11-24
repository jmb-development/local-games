import XCTest
#if canImport(simd)
import simd
#endif
@testable import RealtimeKit

/// What a scene draws for the shared toy person (`ToyFigure.models` and `mesh`), in every outfit: ten meshes a
/// figure, two of them casting shadows; the cap, band and mitt only when worn; the meshes the same size as the
/// figure's numbers, closed and facing out, each part sampling its own colour cell. Spoon Ball's draw budget and
/// team looks are checked in `BaseballFigureMeshTests`.
final class ToyFigureMeshTests: XCTestCase {
    typealias Fig = ToyFigure

    /// Every outfit: cap or not, band or not, a mitt on either hand or none.
    private var outfits: [Fig.Outfit] {
        var all: [Fig.Outfit] = []
        for cap in [true, false] {
            for band in [false, true] {
                for mitt in [nil, Fig.Side.left, .right] { all.append(Fig.Outfit(cap: cap, band: band, mitt: mitt)) }
            }
        }
        return all
    }

    private let joints: Set<String> = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                       "thighLeft", "shinLeft", "thighRight", "shinRight", "footLeft", "footRight"]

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
        case "shinRight": return pose.shinRight
        case "footLeft": return pose.footLeft
        default: return pose.footRight
        }
    }

    /// Twelve draws in every outfit (one mesh on each joint, the feet their own since they turn at the ankle; the mitt forearm's two take turns), only the chest and
    /// the head casting shadows; the cap, the band and the mitt are there exactly when the outfit wears them.
    func testEveryOutfitIsTenDrawsAndTwoShadows() {
        for outfit in outfits {
            let models = Fig.models(outfit)
            XCTAssertEqual(Fig.drawn(models, mitt: true), 12, "\(outfit)")
            XCTAssertEqual(Fig.drawn(models, mitt: false), 12, "\(outfit)")
            XCTAssertEqual(models.count, outfit.mitt == nil ? 12 : 13, "\(outfit)")
            XCTAssertEqual(Set(models.filter(\.castsShadow).map(\.joint)), ["chest", "head"])
            XCTAssertEqual(Set(models.map(\.joint)), joints)
            for mitt in [false, true] {
                let shown = models.filter { $0.showing == .always || $0.showing == (mitt ? .mitt : .bare) }
                XCTAssertEqual(Set(shown.map(\.joint)).count, shown.count, "one mesh a joint")
            }
            let parts = models.flatMap(\.parts)
            XCTAssertEqual(parts.contains { $0.name == "crown" }, outfit.cap)
            XCTAssertEqual(parts.contains { $0.name == "brim" }, outfit.cap)
            XCTAssertEqual(parts.contains { $0.swatch == .cream }, outfit.band)
            let mitts = models.filter { $0.parts.contains { $0.swatch == .linen } }
            if let side = outfit.mitt {
                XCTAssertEqual(mitts.map(\.joint), [side == .left ? "foreLeft" : "foreRight"])
                XCTAssertEqual(mitts.first?.showing, .mitt)
            } else {
                XCTAssertTrue(mitts.isEmpty)
                XCTAssertTrue(models.allSatisfy { $0.showing == .always })
            }
            let triangles = models.filter { $0.showing != .bare }.reduce(0) { $0 + Fig.mesh($1).triangles }
            XCTAssertLessThan(triangles, 6000, "cheap to draw")
        }
    }

    /// Standing, the top of the meshes is the cap's top (6) with a cap, the head's without, and the soles are on
    /// the table; every vertex samples the middle of its part's colour cell.
    func testTheMeshesStandOnTheTable() {
        let standing = Fig.standing
        for outfit in outfits {
            var top: Float = -1, bottom: Float = 99
            for model in Fig.models(outfit) where model.showing != .bare {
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
            let head = Fig.hipY + Fig.neckUp + Fig.headUp + Fig.headRadius
            XCTAssertEqual(top, outfit.cap ? Fig.height : head, accuracy: 0.02, "\(outfit)")
            XCTAssertEqual(bottom, 0, accuracy: 0.03)
        }
    }

    /// Every triangle faces out (its winding agrees with its normals), every normal is a unit, every index is in
    /// range: no part shows its inside or goes dark.
    func testEveryTriangleFacesOut() {
        for outfit in outfits {
            for model in Fig.models(outfit) {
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
    }

    /// A part's mesh reaches as far as its shape: a ball to its half-sizes, a rounded box to its corners' arcs.
    func testThePartsAreTheirSize() {
        for model in Fig.models(Fig.Outfit(cap: true, band: true, mitt: .left)) {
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
                if case let .ring(tube, _) = part.shape {
                    // A ring: its tube's middle through the half-sizes' x and z, so it reaches a tube further.
                    for k in [0, 2] {
                        XCTAssertEqual(hi[k], part.half[k] + tube, accuracy: 0.002, "\(part.name) \(k)")
                        XCTAssertEqual(lo[k], -part.half[k] - tube, accuracy: 0.002, "\(part.name) \(k)")
                    }
                    XCTAssertEqual(hi[1], tube, accuracy: 0.15 * tube, part.name)
                    continue
                }
                for k in 0..<3 {
                    XCTAssertEqual(hi[k], part.half[k], accuracy: 0.002, "\(part.name) \(k)")
                    XCTAssertEqual(lo[k], -part.half[k], accuracy: 0.002, "\(part.name) \(k)")
                }
            }
        }
    }
}
