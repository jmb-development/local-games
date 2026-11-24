import XCTest
import GameCore
#if canImport(simd)
import simd
#endif
@testable import RealtimeKit

/// The person's finish and kit (`ToyFigure.models(_:person:cosmetics:)`): hands, sleeves, socks and shoes where
/// the plain figure's were (so no grip, reach or footing moves), the hair's locks and fringes never over the
/// painted eyes, the body shapes cosmetic, and the cosmetic slots (a hat, a held item) still ten draws.
final class ToyFigureKitTests: XCTestCase {
    typealias Fig = ToyFigure

    private let capped = Fig.Outfit(cap: true, band: true, mitt: .left)
    private let bare = Fig.Outfit(cap: false)

    private func parts(_ models: [Fig.Model], _ joint: String, showing: Fig.Showing? = nil) -> [Fig.Part] {
        models.filter { $0.joint == joint && (showing == nil || $0.showing == showing) }.flatMap(\.parts)
    }

    /// The hand's middle is where the plain figure's was (every grip holds), the sole's bottom where the plain
    /// shoe's was (the feet stay on the table), and the kit's parts take the kit's colours.
    func testHandsAndShoesStayWhereTheyWere() {
        for build in 0..<3 {
            for undershirt in [false, true] {
                let models = Fig.models(bare, person: Fig.Person(build: build, undershirt: undershirt))
                for joint in ["foreLeft", "foreRight"] {
                    let fore = parts(models, joint)
                    XCTAssertEqual(fore.first { $0.name == "hand" }?.centre.y, -Fig.foreArm)
                    XCTAssertEqual(fore.first { $0.name == "hand" }?.swatch, .skin)
                    XCTAssertEqual(fore.first { $0.name == "forearm" }?.swatch, undershirt ? .under : .skin)
                }
                for side in ["Left", "Right"] {
                    // The shoe on the foot (from the ankle), the sock on the shin.
                    let shin = parts(models, "foot\(side)")
                    let sole = shin.first { $0.name == "sole" }!
                    XCTAssertEqual(sole.centre.y - sole.half.y, -Fig.shoeDrop - Fig.shoe.y / 2, accuracy: 1e-4)
                    XCTAssertEqual(sole.swatch, .sole)
                    XCTAssertEqual(shin.first { $0.name == "shoe" }?.swatch, .shoe)
                    XCTAssertEqual(parts(models, "shin\(side)").first { $0.name == "sock" }?.swatch, .sock)
                    // Nothing of the shoe reaches past the plain shoe's toe or below its sole.
                    let toe = shin.first { $0.name == "toe" }!
                    XCTAssertLessThanOrEqual(toe.centre.x + toe.half.x, Fig.shoeAhead + Fig.shoe.x / 2 + 1e-4)
                }
            }
        }
        // The mitt hand still has its mitt, over the forearm.
        let mitt = Fig.models(capped, person: Fig.Person()).first { $0.name == "mitt" }!
        XCTAssertEqual(Set(mitt.parts.map(\.name)), ["forearm", "palm", "lip", "thumb", "cuff"])
    }

    /// The shape (round, broad) and the undershirt are cosmetic: the same joints, models and shadow casters, and
    /// the torso itself the same box (a round middle and broad shoulders are parts over it).
    func testShapesAreCosmetic() {
        let plain = Fig.models(capped, person: Fig.Person())
        for shape in 0..<3 {
            let models = Fig.models(capped, person: Fig.Person(shape: shape, undershirt: shape == 1))
            XCTAssertEqual(models.map(\.joint), plain.map(\.joint))
            XCTAssertEqual(models.map(\.castsShadow), plain.map(\.castsShadow))
            let torso = { (m: [Fig.Model]) in self.parts(m, "chest").first { $0.name == "torso" }! }
            XCTAssertEqual(torso(models), torso(plain))
            let names = Set(parts(models, "chest").map(\.name))
            XCTAssertTrue(names.isSuperset(of: ["shoulder", "collar", "band"]))
            XCTAssertEqual(names.contains("middle"), shape == 1)
        }
    }

    /// No lock, curl, fringe or bun of any haircut covers a painted eye from the game's 26 to 35 degree cameras,
    /// facing the camera or turned 30 degrees from it, under a team cap or bare: a fringe stays above the brows.
    func testHairNeverCoversTheEyes() {
        for head in 0..<4 {
            for hair in 1..<9 {
                for cut in 0..<AvatarLook.cutNames(hair: hair).count {
                    for outfit in [capped, bare] {
                        let person = Fig.Person(head: head, hair: hair, cut: cut)
                        let hairParts = Fig.headParts(person, outfit: outfit, torsoTop: Fig.torsoTop)
                            .filter { $0.swatch == .hair && $0.shape == .ball }
                        let blocked = eyeBlocked(person, by: hairParts)
                        XCTAssertLessThan(blocked, 0.1, "head \(head) hair \(hair) cut \(cut) cap \(outfit.cap)")
                    }
                }
            }
        }
    }

    /// The share of painted-eye points (both eyes, both cameras, three turns) from which a ray to the camera hits
    /// one of `parts` (balls, turned).
    private func eyeBlocked(_ person: Fig.Person, by parts: [Fig.Part]) -> Float {
        let H = person.headHalf, c = SIMD3<Float>(0, Fig.headUp + person.lift, 0)
        let eye = Fig.face(head: person.head).eye
        func hits(_ p: SIMD3<Float>, _ d: SIMD3<Float>) -> Bool {
            for part in parts {
                let o = part.turn.conjugate.act(p - part.centre) / part.half
                let v = part.turn.conjugate.act(d) / part.half
                let a = simd_dot(v, v), b = 2 * simd_dot(o, v), k = simd_dot(o, o) - 1
                let disc = b * b - 4 * a * k
                if disc >= 0, (-b + disc.squareRoot()) / (2 * a) > 1e-3 { return true }
            }
            return false
        }
        var seen = 0, all = 0
        for elevation in [Float(26), 35] {
            for turn in [Float(0), 30, -30] {
                let e = elevation * .pi / 180, t = turn * .pi / 180
                let toCamera = SIMD3<Float>(cos(e) * cos(t), sin(e), cos(e) * sin(t))
                for side in [Float(-1), 1] {
                    for (dz, dy) in [(Float(0), Float(0)), (0.1, 0), (-0.1, 0), (0, 0.1), (0, -0.1)] {
                        let z = side * eye.x + dz, y = eye.y + dy
                        let dir = SIMD3<Float>((1 - z * z - y * y).squareRoot(), y, z)
                        let p = c + dir * H + dir * 0.01
                        all += 1
                        if hits(p, toCamera) { seen += 1 }
                    }
                }
            }
        }
        return Float(seen) / Float(all)
    }

    /// The cosmetic slots: a hat takes the headwear slot (over the team cap only when it says so), a held item
    /// goes on its hand's forearm, and a figure with both is still ten draws with the same two shadow casters.
    func testCosmeticSlots() {
        let person = Fig.Person(head: 1, hair: 2)
        XCTAssertEqual(Fig.Cosmetics.none.key, "")
        let hat = Fig.Hat(.bucket, tint: .team)
        XCTAssertEqual(Fig.Headwear.of(person, outfit: capped, cosmetics: .init(hat: hat)), .teamCap)
        XCTAssertEqual(Fig.Headwear.of(person, outfit: bare, cosmetics: .init(hat: hat)), .cosmetic(hat))
        let over = Fig.Hat(.visor, tint: .team, overTeamCap: true)
        XCTAssertEqual(Fig.Headwear.of(person, outfit: capped, cosmetics: .init(hat: over)), .cosmetic(over))
        XCTAssertFalse(Fig.Headwear.cosmetic(over).coversTop, "a visor shows the hair on top")

        for shape in Fig.Hat.Shape.allCases {
            for held in Fig.Held.Shape.allCases {
                for outfit in [capped, bare] {
                    let cosmetics = Fig.Cosmetics(hat: Fig.Hat(shape, overTeamCap: true), held: Fig.Held(held))
                    let models = Fig.models(outfit, person: person, cosmetics: cosmetics)
                    XCTAssertEqual(Fig.drawn(models, mitt: true), 12)
                    XCTAssertEqual(Set(models.filter(\.castsShadow).map(\.joint)), ["chest", "head"])
                    let head = parts(models, "head")
                    XCTAssertFalse(head.contains { $0.name == "crown" }, "the hat replaced the cap")
                    XCTAssertTrue(head.contains { $0.name.hasPrefix(shape == .visor ? "visor" : shape == .beret ? "beret" : "hat") })
                    // The held item on the right hand only.
                    XCTAssertGreaterThan(parts(models, "foreRight").count, parts(models, "foreLeft", showing: .bare).count)
                    // Faces out, like every other part.
                    for model in models {
                        let m = Fig.mesh(model, atlas: true)
                        for t in 0..<m.triangles {
                            let i = (0..<3).map { Int(m.indices[3 * t + $0]) }
                            let n = simd_cross(m.positions[i[1]] - m.positions[i[0]], m.positions[i[2]] - m.positions[i[0]])
                            guard simd_length(n) > 1e-7 else { continue }
                            XCTAssertGreaterThanOrEqual(simd_dot(n, m.normals[i[0]] + m.normals[i[1]] + m.normals[i[2]]), 0,
                                                        "\(model.name) \(shape) \(held)")
                        }
                    }
                }
            }
        }
        // No cosmetics: the figure is the one without the parameter.
        XCTAssertEqual(Fig.models(capped, person: person, cosmetics: .none), Fig.models(capped, person: person))
    }

    /// The new extras: a headband shows below a team cap's brim (outside the crown) and above the brows; earrings
    /// hang under the ears.
    func testHeadbandAndEarrings() {
        for head in 0..<4 {
            let band = Fig.headParts(Fig.Person(head: head, hair: 1, extra: 6), outfit: capped, torsoTop: Fig.torsoTop)
            let ring = band.first { $0.name == "headband" }!, crown = band.first { $0.name == "crown" }!
            let front = ring.centre + SIMD3(ring.half.x, 0, 0)
            XCTAssertGreaterThan(simd_length((front - crown.centre) / crown.half), 1, "head \(head)")
            let c = Fig.headUp, brow = Fig.face(head: head).brow * Fig.Person(head: head).headHalf.y
            // Its front's lower edge (with whatever tilt it has) is above the brows.
            XCTAssertGreaterThan(ring.centre.y + ring.turn.act([ring.half.x, 0, 0]).y - c - 0.1, brow, "head \(head)")
            let rings = Fig.headParts(Fig.Person(head: head, extra: 7), outfit: bare, torsoTop: Fig.torsoTop)
            XCTAssertEqual(rings.filter { $0.name == "earring" }.count, 2)
        }
    }
}
