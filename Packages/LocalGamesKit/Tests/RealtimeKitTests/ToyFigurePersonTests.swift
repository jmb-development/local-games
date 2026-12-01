import XCTest
import GameCore
#if canImport(simd)
import simd
#endif
@testable import RealtimeKit

/// The toy person as a particular person (`ToyFigure.models(_:person:)`): still ten meshes and two shadow casters
/// in one material, cheap in triangles, every part painted from the figure's atlas (the face from the face
/// square, the rest from the middle of its cell), closed shapes facing out, the cap fitting every head, the hair
/// showing under a team cap, the painted eyes seen under the brim from the game cameras, and the body parts
/// cosmetic (no joint moves).
final class ToyFigurePersonTests: XCTestCase {
    typealias Fig = ToyFigure

    private let joints: Set<String> = ["chest", "head", "upperLeft", "foreLeft", "upperRight", "foreRight",
                                       "thighLeft", "shinLeft", "thighRight", "shinRight", "footLeft", "footRight"]

    /// Every head and hair under a team cap and bare, with each extra that has a shape, every cut of every hair
    /// on two heads, and every build, height and shape on one head.
    private var people: [Fig.Person] {
        var all: [Fig.Person] = []
        for head in 0..<4 {
            for hair in 0..<9 {
                for extra in [0, 1, 4, 5, 6, 7] { all.append(Fig.Person(head: head, hair: hair, extra: extra)) }
            }
        }
        for head in [1, 3] {
            for hair in 0..<9 {
                for cut in 1..<AvatarLook.cutCount {
                    all.append(Fig.Person(head: head, hair: hair, extra: 1, cut: cut, undershirt: true))
                }
            }
        }
        for build in 0..<3 {
            for height in 0..<3 {
                for shape in 0..<3 {
                    all.append(Fig.Person(head: 2, hair: 3, extra: 1, build: build, height: height, shape: shape))
                }
            }
        }
        return all
    }

    /// Every hair style and cut (`AvatarLook.cutNames`), for the hair checks.
    private var haircuts: [(hair: Int, cut: Int)] {
        (1..<9).flatMap { hair in (0..<AvatarLook.cutNames(hair: hair).count).map { (hair, $0) } }
    }
    private let outfits = [Fig.Outfit(cap: true, band: true, mitt: .left), Fig.Outfit(cap: false, band: false, mitt: nil)]

    func testStillTenDrawsTwoShadowsAndFewTriangles() {
        var most = 0, busiest = ""
        for person in people {
            for outfit in outfits {
                let models = Fig.models(outfit, person: person)
                XCTAssertEqual(Fig.drawn(models, mitt: true), 12)
                XCTAssertEqual(Fig.drawn(models, mitt: false), 12)
                XCTAssertEqual(Set(models.map(\.joint)), joints)
                XCTAssertEqual(Set(models.filter(\.castsShadow).map(\.joint)), ["chest", "head"])
                let triangles = models.filter { $0.showing != .bare }.reduce(0) { $0 + Fig.mesh($1, atlas: true).triangles }
                if triangles > most { (most, busiest) = (triangles, "\(person) cap \(outfit.cap)") }
            }
        }
        // The plain figure is about 4,400 triangles; the busiest person (coils under a cap, glasses, hands, shoes
        // and socks) under 9,500: eighteen of them are about 170,000, a small share of what a phone draws a frame
        // (and the draws, which cost far more, are still ten a figure).
        XCTAssertLessThan(most, 9500, "the busiest person: \(busiest)")
    }

    /// Every vertex samples the atlas where it should: the face's from inside the face square's circle, every
    /// other part's from the very middle of its swatch's cell.
    func testEveryPartSamplesItsCellOrTheFace() {
        for person in people.prefix(40) + people.suffix(9) {
            for model in Fig.models(outfits[0], person: person) {
                for part in model.parts {
                    let mesh = Fig.mesh(Fig.Model(name: "", joint: "", parts: [part], castsShadow: false,
                                                  showing: .always), atlas: true)
                    for uv in mesh.uvs {
                        let image = SIMD2(uv.x, 1 - uv.y)
                        if part.painted {
                            XCTAssertTrue(Fig.Atlas.inFace(image))
                            let r = (image - Fig.Atlas.faceCentre) / SIMD2(Fig.Atlas.faceRadius / 2, Fig.Atlas.faceRadius)
                            XCTAssertLessThanOrEqual(simd_length(r), 1.0001)
                        } else {
                            XCTAssertEqual(Fig.Atlas.swatch(image), part.swatch, part.name)
                            XCTAssertEqual(image, Fig.Atlas.cell(part.swatch), part.name)
                        }
                    }
                }
            }
        }
        // The cells fit the grid, and only the face is painted.
        for swatch in Fig.Swatch.allCases {
            XCTAssertLessThan(swatch.rawValue, Fig.Atlas.columns * Fig.Atlas.rows)
            XCTAssertEqual(Fig.Atlas.swatch(Fig.Atlas.cell(swatch)), swatch)
        }
        let head = Fig.models(outfits[0], person: Fig.Person()).first { $0.joint == "head" }!
        XCTAssertEqual(head.parts.filter(\.painted).map(\.name), ["face"])
    }

    /// The shaped parts are closed where they should be and face out: each triangle's winding agrees with its
    /// vertices' normals.
    func testTrianglesFaceOut() {
        for person in [Fig.Person(head: 1, hair: 3, extra: 1), Fig.Person(head: 2, hair: 8, extra: 4),
                       Fig.Person(head: 3, hair: 2, extra: 5), Fig.Person(head: 0, hair: 6, extra: 4)] {
            for outfit in outfits {
                for model in Fig.models(outfit, person: person) {
                    let m = Fig.mesh(model, atlas: true)
                    var against = 0
                    for t in 0..<m.triangles {
                        let i = (0..<3).map { Int(m.indices[3 * t + $0]) }
                        let n = simd_cross(m.positions[i[1]] - m.positions[i[0]], m.positions[i[2]] - m.positions[i[0]])
                        guard simd_length(n) > 1e-7 else { continue }
                        if simd_dot(n, m.normals[i[0]] + m.normals[i[1]] + m.normals[i[2]]) < 0 { against += 1 }
                    }
                    XCTAssertEqual(against, 0, "\(model.name) \(person)")
                }
            }
        }
    }

    /// The face is the front half of the head, the scalp the back, together the whole head: no gap, no overlap.
    func testTheFaceAndScalpMakeOneHead() {
        for head in 0..<4 {
            let parts = Fig.headParts(Fig.Person(head: head), outfit: outfits[0], torsoTop: Fig.torsoTop)
            let face = parts.first { $0.name == "face" }!, scalp = parts.first { $0.name == "scalp" }!
            let mesh = { (p: Fig.Part) in Fig.mesh(Fig.Model(name: "", joint: "", parts: [p], castsShadow: false,
                                                               showing: .always)) }
            var whole = face
            whole.shape = .blob(square: Fig.Person(head: head).headSquareness, region: .whole)
            XCTAssertEqual(mesh(face).triangles + mesh(scalp).triangles, mesh(whole).triangles)
            XCTAssertGreaterThan(mesh(face).triangles, mesh(whole).triangles / 3)
        }
    }

    /// The cap fits every head: every point of the head above the crown's middle is inside the crown, so no skin
    /// shows through a cap; and the cap still points the way the figure looks (the brim ahead of the face).
    func testTheCapFitsEveryHead() {
        for head in 0..<4 {
            for height in 0..<3 {
                let person = Fig.Person(head: head, height: height)
                let parts = Fig.headParts(person, outfit: outfits[0], torsoTop: Fig.torsoTop)
                guard let crown = parts.first(where: { $0.name == "crown" }),
                      let face = parts.first(where: { $0.name == "face" }),
                      let brim = parts.first(where: { $0.name == "brim" })
                else { return XCTFail("a head and a cap") }
                for skin in parts where skin.name == "face" || skin.name == "scalp" {
                    let m = Fig.mesh(Fig.Model(name: "", joint: "", parts: [skin], castsShadow: false, showing: .always))
                    for p in m.positions where p.y > crown.centre.y {
                        let q = (p - crown.centre) / crown.half
                        XCTAssertLessThan(simd_length(q), 1.0, "head \(head) height \(height)")
                    }
                }
                XCTAssertGreaterThan(brim.centre.x - brim.half.x, face.centre.x + face.half.x * 0.4)
                XCTAssertGreaterThan(brim.centre.x + brim.half.x, face.centre.x + face.half.x + 0.4)
            }
        }
    }

    /// Under a team cap every hair style but none still shows: some of its hair stands outside the cap's crown and
    /// outside the head, round the sides or the back (a cap never makes two people the same). Long hair, curls and
    /// a bun show the most.
    func testHairShowsUnderATeamCap() {
        for head in 0..<4 {
            for (hair, cut) in haircuts {
                let person = Fig.Person(head: head, hair: hair, cut: cut)
                let parts = Fig.headParts(person, outfit: outfits[0], torsoTop: Fig.torsoTop)
                let crown = parts.first { $0.name == "crown" }!
                let H = person.headHalf, c = SIMD3<Float>(0, Fig.headUp + person.lift, 0)
                var showing = 0
                for part in parts where part.swatch == .hair {
                    let m = Fig.mesh(Fig.Model(name: "", joint: "", parts: [part], castsShadow: false, showing: .always))
                    for p in m.positions {
                        let inCrown = simd_length((p - crown.centre) / crown.half) < 1
                        let inHead = simd_length((p - c) / H) < 1
                        if !inCrown, !inHead { showing += 1 }
                    }
                }
                XCTAssertGreaterThan(showing, 40, "hair \(hair) cut \(cut) head \(head)")
            }
        }
    }

    /// The painted face reads like the portrait's on a toy head: each eye at least a pixel or so across at a deep
    /// fielder's 34 pt, but small and well spaced (the gap between the eyes at least half an eye, so arcs and dots never
    /// merge into one band), under the brows and over the mouth without touching them, and a pair of glasses'
    /// lens wider than the eye with skin round it (wire rims, not goggles).
    func testThePaintedFaceIsSmallAndWellSpaced() {
        let points: Float = 34 / Fig.height
        let eye = Fig.paintedEyeRadius
        XCTAssertGreaterThan(2 * eye * Fig.headRadius * points, 1.2, "an eye at a deep fielder's size, in points")
        // The portrait's eye is 11 % of its head's width; the figure's may be a little bolder, never a goggle.
        XCTAssertLessThan(eye, 0.15, "an eye's width in the head's")
        for head in 0..<4 {
            let placed = Fig.face(head: head)
            // An eye's dot is 2.3 radii tall (`AvatarPainter.face`), its arcs 2.6 radii wide.
            let eyeTop = placed.eye.y + eye * 1.15, eyeBottom = placed.eye.y - eye * 1.15
            // The gap between the eyes (their arcs' inner ends) at least half an eye wide: two eyes, never one band.
            XCTAssertGreaterThan(2 * placed.eye.x - 2.6 * eye, 1.3 * eye, "head \(head): the gap between the eyes")
            XCTAssertGreaterThan(placed.brow - eyeTop, 0.05, "head \(head): brows clear of the eyes")
            XCTAssertGreaterThan(eyeBottom - placed.mouth, 0.15, "head \(head): room for the nose")
            XCTAssertLessThan(placed.eye.x * placed.eye.x + eyeBottom * eyeBottom, 1, "head \(head): on the face")
        }
        XCTAssertGreaterThan(Fig.glassesLensRadius - Fig.glassesRimTube, eye * 1.15 * 1.4, "skin inside the lens")
        XCTAssertLessThan(Fig.glassesRimTube, 0.4 * eye, "wire rims")
    }

    /// From the game's 26 and 35 degree cameras most of each eye shows under the brim and the crown, on every head
    /// shape, facing the camera or turned 30 degrees from it.
    func testThePaintedEyesShowUnderTheBrim() {
        for head in 0..<4 {
            let person = Fig.Person(head: head)
            let parts = Fig.headParts(person, outfit: outfits[0], torsoTop: Fig.torsoTop)
            let crown = parts.first { $0.name == "crown" }!, brim = parts.first { $0.name == "brim" }!
            let H = person.headHalf, c = SIMD3<Float>(0, Fig.headUp + person.lift, 0)
            func blocked(_ p: SIMD3<Float>, _ d: SIMD3<Float>) -> Bool {
                let o = brim.turn.conjugate.act(p - brim.centre), v = brim.turn.conjugate.act(d)
                if brim.shape == .ball {
                    // A rounded brim: the ray against the ellipsoid it is.
                    let ob = o / brim.half, vb = v / brim.half
                    let qa = simd_dot(vb, vb), qb = 2 * simd_dot(ob, vb), qc = simd_dot(ob, ob) - 1
                    let disc = qb * qb - 4 * qa * qc
                    if disc >= 0, (-qb + disc.squareRoot()) / (2 * qa) > 1e-4 { return true }
                } else {
                var near: Float = 1e-4, far = Float.greatestFiniteMagnitude, inBox = true
                for k in 0..<3 {
                    if abs(v[k]) < 1e-7 {
                        if abs(o[k]) > brim.half[k] { inBox = false }
                    } else {
                        var a = (-brim.half[k] - o[k]) / v[k], b = (brim.half[k] - o[k]) / v[k]
                        if a > b { swap(&a, &b) }
                        near = max(near, a)
                        far = min(far, b)
                    }
                }
                if inBox, near <= far { return true }
                }
                let oc = (p - crown.centre) / crown.half, vc = d / crown.half
                let qa = simd_dot(vc, vc), qb = 2 * simd_dot(oc, vc), qc = simd_dot(oc, oc) - 1
                let disc = qb * qb - 4 * qa * qc
                return disc >= 0 && (-qb + disc.squareRoot()) / (2 * qa) > 1e-4
            }
            for elevation in [Float(26), 35] {
                for turn in [Float(0), 30, -30] {
                    let e = elevation * .pi / 180, t = turn * .pi / 180
                    let toCamera = SIMD3<Float>(cos(e) * cos(t), sin(e), cos(e) * sin(t))
                    for side in [Float(-1), 1] {
                        var seen = 0, all = 0
                        // Points over the painted eye's disc, on the head's surface.
                        for i in 0..<9 {
                            for j in 0..<9 {
                                let dz = (Float(i) / 8 - 0.5) * 2 * Fig.paintedEyeRadius
                                let dy = (Float(j) / 8 - 0.5) * 2 * Fig.paintedEyeRadius
                                guard dz * dz + dy * dy <= Fig.paintedEyeRadius * Fig.paintedEyeRadius else { continue }
                                let eye = Fig.face(head: head).eye
                                let z = side * eye.x + dz, y = eye.y + dy
                                let dir = SIMD3<Float>((1 - z * z - y * y).squareRoot(), y, z)
                                // On the head's true surface (a soft square head is squared off, `Shape.blob`).
                                let e = person.headSquareness
                                func shaped(_ v: Float) -> Float { (v < 0 ? -1 : 1) * pow(abs(v), e) }
                                let p = c + SIMD3(shaped(dir.x), shaped(dir.y), shaped(dir.z)) * H + dir * 0.01
                                all += 1
                                if !blocked(p, toCamera) { seen += 1 }
                            }
                        }
                        XCTAssertGreaterThan(Float(seen) / Float(all), 0.6,
                                             "head \(head) eye \(side) at \(elevation) degrees, turned \(turn)")
                    }
                }
            }
        }
    }

    /// Build and height are cosmetic: the meshes hang from the same joints at the same places (no pose, reach or
    /// hitbox reads them), the legs and shoes are the same length, a tall person's top is higher than a middle
    /// one's and a short one's lower, and the head stays joined on (the neck reaches the torso).
    func testBuildAndHeightAreCosmetic() {
        let middle = Fig.Person(), short = Fig.Person(height: 1), tall = Fig.Person(height: 2)
        XCTAssertLessThan(short.top(cap: true), middle.top(cap: true))
        XCTAssertGreaterThan(tall.top(cap: true), middle.top(cap: true))
        XCTAssertEqual(middle.top(cap: true), Fig.height, accuracy: 1e-5)
        XCTAssertLessThan(tall.top(cap: true) - short.top(cap: true), Fig.height * 0.12, "a toy's range, not a giant")
        for build in 0..<3 {
            for height in 0..<3 {
                let person = Fig.Person(build: build, height: height)
                let models = Fig.models(outfits[0], person: person)
                XCTAssertEqual(models.map(\.joint), Fig.models(outfits[0]).map(\.joint))
                // Shoes and leg lengths unchanged (the soles stay on the table).
                for model in models where model.joint.hasPrefix("foot") {
                    let shoe = model.parts.first { $0.name == "shoe" }!
                    XCTAssertEqual(shoe.centre, [Fig.shoeAhead, -Fig.shoeDrop, 0])
                }
                // The head and the torso meet: the neck (or the head itself) reaches down into the torso.
                let chest = models.first { $0.joint == "chest" }!.parts.first { $0.name == "torso" }!
                let torsoTopInHead = chest.centre.y + chest.half.y - Fig.neckUp
                let head = Fig.headParts(person, outfit: outfits[0], torsoTop: chest.centre.y + chest.half.y)
                let lowest = head.filter { $0.name == "face" || $0.name == "neck" }
                    .map { $0.centre.y - $0.half.y }.min()!
                XCTAssertLessThan(lowest, torsoTopInHead + 0.02, "build \(build) height \(height)")
                // The torso still covers the shoulders.
                XCTAssertGreaterThan(chest.centre.y + chest.half.y, Fig.shoulderUp)
            }
        }
    }

    /// A look's own hat shows only without a team cap, and a crown only bare-headed.
    func testHeadwear() {
        let capped = outfits[0], bare = outfits[1]
        XCTAssertEqual(Fig.Headwear.of(Fig.Person(hair: 7), outfit: capped), .teamCap)
        XCTAssertEqual(Fig.Headwear.of(Fig.Person(hair: 7), outfit: bare), .cap)
        XCTAssertEqual(Fig.Headwear.of(Fig.Person(hair: 8), outfit: bare), .beanie)
        XCTAssertEqual(Fig.Headwear.of(Fig.Person(hair: 1, extra: 5), outfit: bare), .crown)
        XCTAssertEqual(Fig.Headwear.of(Fig.Person(hair: 1, extra: 5), outfit: capped), .teamCap)
        let own = Fig.headParts(Fig.Person(hair: 7), outfit: bare, torsoTop: Fig.torsoTop)
        XCTAssertEqual(own.first { $0.name == "crown" }?.swatch, .hat)
        let team = Fig.headParts(Fig.Person(hair: 7), outfit: capped, torsoTop: Fig.torsoTop)
        XCTAssertEqual(team.first { $0.name == "crown" }?.swatch, .paint)
        XCTAssertEqual(Fig.Person(AvatarLook(head: 2, hair: 4, extra: 1, build: 2, height: 1)),
                       Fig.Person(head: 2, hair: 4, extra: 1, build: 2, height: 1))
    }
}

extension ToyFigurePersonTests {
    /// Under a team cap no hair pokes up through the crown: every hair point above the crown's middle height is
    /// inside it (seen on a phone: a wide head's short hair showed through the cap).
    func testNoHairThroughTheCap() {
        for head in 0..<4 {
            for (hair, cut) in haircuts {
                let person = ToyFigure.Person(head: head, hair: hair, cut: cut)
                let parts = ToyFigure.headParts(person, outfit: ToyFigure.Outfit(cap: true), torsoTop: ToyFigure.torsoTop)
                let crown = parts.first { $0.name == "crown" }!
                for part in parts where part.swatch == .hair && part.name == "hair" {
                    let m = ToyFigure.mesh(ToyFigure.Model(name: "", joint: "", parts: [part], castsShadow: false,
                                                           showing: .always))
                    var used = Set<UInt32>(m.indices)
                    used = used.filter { m.positions[Int($0)].y > crown.centre.y }
                    for i in used {
                        XCTAssertLessThan(simd_length((m.positions[Int(i)] - crown.centre) / crown.half), 1,
                                          "head \(head) hair \(hair) cut \(cut)")
                    }
                }
            }
        }
    }
}

extension ToyFigurePersonTests {
    /// Hair never swings into the shoulders or the torso: with the head turned as far as it goes either way (and
    /// the chest leaning and twisting, as running and throwing do), no hair point is inside a sleeve or the torso
    /// (seen on a phone: long hair through the shoulders on a turned head).
    func testHairClearsTheShouldersAsTheHeadTurns() {
        var drives: [ToyFigure.Drive] = []
        for look in [Float(-1.2), -0.6, 0, 0.6, 1.2] {
            for (lean, twist) in [(Float(0), Float(0)), (0.4, 0), (0, 0.5), (0, -0.5)] {
                var d = ToyFigure.Drive()
                d.look = look
                d.lean = lean
                d.twist = twist
                drives.append(d)
            }
        }
        func segment(_ p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            let t = min(max(simd_dot(p - a, b - a) / simd_length_squared(b - a), 0), 1)
            return simd_length(p - (a + (b - a) * t))
        }
        for build in 0..<3 {
            for height in 0..<3 {
                for (hair, cut) in haircuts where hair < 7 {
                    for cap in [true, false] {
                        let person = ToyFigure.Person(head: 3, hair: hair, build: build, height: height, cut: cut)
                        let outfit = ToyFigure.Outfit(cap: cap)
                        let models = ToyFigure.models(outfit, person: person)
                        let torso = models.first { $0.joint == "chest" }!.parts.first { $0.name == "torso" }!
                        let head = models.first { $0.joint == "head" }!
                        let points = head.parts.filter { $0.swatch == .hair }.flatMap {
                            ToyFigure.mesh(ToyFigure.Model(name: "", joint: "", parts: [$0], castsShadow: false,
                                                           showing: .always)).positions
                        }
                        let arm = ToyFigure.armRadius * person.limbScale
                        for drive in drives {
                            let pose = ToyFigure.pose(drive)
                            var worst: Float = 99
                            for local in points {
                                let p = pose.head.point(local)
                                for (upper, fore) in [(pose.upperLeft, pose.foreLeft), (pose.upperRight, pose.foreRight)] {
                                    worst = min(worst, segment(p, upper.position, fore.position) - arm)
                                }
                                // Inside the torso box (in the chest's frame), less its rounded corners.
                                let q = pose.chest.rotation.conjugate.act(p - pose.chest.position) - torso.centre
                                let inside = torso.half - SIMD3(abs(q.x), abs(q.y), abs(q.z)) - SIMD3(repeating: 0.12)
                                if inside.x > 0, inside.y > 0, inside.z > 0 { worst = min(worst, -min(inside.x, inside.y, inside.z)) }
                            }
                            XCTAssertGreaterThan(worst, -0.03,
                                                 "hair \(hair) cut \(cut) cap \(cap) build \(build) height \(height) look \(drive.look)")
                        }
                    }
                }
            }
        }
    }
}
