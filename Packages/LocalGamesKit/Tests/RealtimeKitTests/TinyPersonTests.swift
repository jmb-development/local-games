import XCTest
import GameCore
@testable import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The tiny people (`TinyPerson`): that every look a saved character can have builds into clean, light meshes, and that
/// the body bends without breaking. How they look is for the pictures (`-LGDebugScreen tiny-people`).
class TinyPersonTests: XCTestCase {
    private typealias P = SIMD3<Float>

    /// Every cut of hair, each on one shape of head (every shape in `TinyPersonSoakTests`).
    var hairdos: [AvatarLook] {
        let cuts = AvatarLook.hairNames.indices.flatMap { hair in AvatarLook.cutNames(hair: hair).indices.map { (hair, $0) } }
        return cuts.enumerated().map { i, cut in AvatarLook(head: (i + cut.1) % 4, hair: cut.0, cut: cut.1) }
    }
    /// Every option of the parts that change the shape, one at a time.
    private static let outfits: [AvatarLook] = [
        AvatarLook.Part.extra, .build, .height, .shape, .facialHair, .undershirt, .socks, .eyes,
    ].flatMap { part in
        (0..<part.count).map { v in
            var look = AvatarLook(hair: 1)
            look[part] = v
            return look
        }
    }

    private func check(_ mesh: TinyMesh, _ name: String) {
        XCTAssertEqual(mesh.uvs.count, mesh.positions.count, name)
        XCTAssertTrue(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && simd_length($0) < 9 }, "\(name): a point is lost")
        XCTAssertTrue(mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 }, "\(name): a normal isn't 1 long")
        XCTAssertTrue(mesh.uvs.allSatisfy { $0.x > 0 && $0.x < 1 && $0.y > 0 && $0.y < 1 }, "\(name): outside the texture")
        // A triangle's own way out agrees with its corners' (else it shows its dark inside).
        var wrong = 0
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let i = (0..<3).map { Int(mesh.indices[t + $0]) }
            let n = simd_cross(mesh.positions[i[1]] - mesh.positions[i[0]], mesh.positions[i[2]] - mesh.positions[i[0]])
            if simd_dot(n, mesh.normals[i[0]] + mesh.normals[i[1]] + mesh.normals[i[2]]) < 0 { wrong += 1 }
        }
        XCTAssertEqual(wrong, 0, "\(name): triangles facing in")
    }

    func testEveryHairdoIsCleanAndLight() {
        var most = 0
        for look in hairdos {
            let model = TinyPerson.model(.init(look), .game), name = "hair \(look.hair) cut \(look.cutIndex) head \(look.head)"
            check(model.head, name)
            most = max(most, model.triangles)
            // No heavier than the toy person it replaces.
            XCTAssertLessThanOrEqual(model.triangles, 9_500, name)
        }
        print("tiny person: at most \(most) triangles in a game")
    }

    func testEveryOutfitIsCleanAndLight() {
        for (i, look) in Self.outfits.enumerated() {
            let cap = i % 2 == 1, model = TinyPerson.model(.init(look, teamCap: cap, band: cap, mark: i % 8), .game)
            check(model.body, "body \(look)")
            check(model.head, "head \(look)")
            XCTAssertLessThanOrEqual(model.triangles, 9_500, "\(look)")
        }
    }

    func testUpCloseItIsStillLightEnoughToTurnOnAPlate() {
        for hair in [1, 2, 3, 8] {
            let model = TinyPerson.model(.init(AvatarLook(hair: hair, extra: 4, facialHair: 3, cut: 1, undershirt: 1), mark: 4), .close)
            check(model.body, "close body")
            check(model.head, "close head \(hair)")
            XCTAssertLessThanOrEqual(model.triangles, 28_000, "hair \(hair)")
        }
    }

    /// Hair and hats may shade the eyes but not cover them, from straight ahead and from a game's camera above.
    func testNothingCoversTheEyes() {
        for look in hairdos {
            for cap in [false, true] {
                let person = TinyPerson.Person(look, teamCap: cap)
                let head = TinyPerson.head(person, .game).mesh, eye = TinyPerson.faceLayout(look.head).eye
                let c = P(0, TinyPerson.headUp + person.lift, 0)
                for i in head.positions.indices {
                    guard let swatch = head.swatches[i], swatch != .skin else { continue }
                    let p = head.positions[i] - c
                    // How high it would seem on the face, looked at from 20 degrees above.
                    let seen = p.y - (0.95 - p.x) * -0.36 * (p.x > 0.95 ? 1 : 0)
                    guard p.x > 0.5, abs(abs(p.z) - eye.x) < 0.13 else { continue }
                    XCTAssertGreaterThan(seen, eye.y + 0.10, "hair \(look.hair) cut \(look.cutIndex) head \(look.head) cap \(cap): \(swatch) at \(p)")
                }
            }
        }
    }

    func testNoHairThroughAHat() {
        for look in hairdos {
            for cap in [true, false] {
                let person = TinyPerson.Person(look, teamCap: cap)
                guard person.hat != .none else { continue }
                let head = TinyPerson.head(person, .game).mesh, c = P(0, TinyPerson.headUp + person.lift, 0)
                let hatTop = head.positions.indices.filter { [.shirt, .hat].contains(head.swatches[$0]) }.map { head.positions[$0] }
                for i in head.positions.indices where head.swatches[i] == .hair {
                    let p = head.positions[i]
                    guard (p - c).y > 0.75 else { continue }
                    // The nearest bit of the hat in the same direction is further out.
                    let d = simd_normalize(p - c)
                    let hat = hatTop.max { simd_dot(simd_normalize($0 - c), d) < simd_dot(simd_normalize($1 - c), d) }
                    if let hat { XCTAssertLessThan(simd_length(p - c), simd_length(hat - c) + 0.05, "hair \(look.hair) cut \(look.cutIndex) head \(look.head)") }
                }
            }
        }
    }

    // MARK: Moving

    func testItStandsSixTallOnTheTable() {
        let all = TinyPerson.model(.init(AvatarLook(hair: 1)), .game).posed(TinyPerson.standing)
        XCTAssertEqual(all.positions.map(\.y).min() ?? 9, 0, accuracy: 0.03)
        XCTAssertEqual(all.positions.map(\.y).max() ?? 0, 5.6, accuracy: 0.5)
    }

    func testItRunsWithoutJumpsOrStretching() {
        var last: TinyPerson.Pose?
        for step in 0...120 {
            var drive = ToyFigure.Drive()
            drive.run = 1
            drive.stride = Float(step) / 120 * 2 * .pi
            let pose = TinyPerson.pose(drive)
            for (a, b, long) in [(TinyPerson.Bone.thighLeft, TinyPerson.Bone.shinLeft, TinyPerson.thigh), (.thighRight, .shinRight, TinyPerson.thigh),
                                 (.shinLeft, .footLeft, TinyPerson.shin), (.shinRight, .footRight, TinyPerson.shin),
                                 (.upperLeft, .foreLeft, TinyPerson.upperArm), (.upperRight, .foreRight, TinyPerson.upperArm)] {
                XCTAssertEqual(simd_distance(pose[a].position, pose[b].position), long, accuracy: 0.02, "\(a) at step \(step)")
            }
            if let last {
                for bone in TinyPerson.Bone.allCases {
                    XCTAssertLessThan(simd_distance(pose[bone].position, last[bone].position), 0.12, "\(bone) at step \(step)")
                    for axis in [P(1, 0, 0), P(0, 1, 0)] {
                        XCTAssertLessThan(simd_distance(pose[bone].rotation.act(axis), last[bone].rotation.act(axis)), 0.30, "\(bone) at step \(step)")
                    }
                }
            }
            last = pose
        }
    }

    /// Bent for the rest pose and back, the mesh is itself; mirrored, a pose is the other side's.
    func testBendingStartsFromTheRestPose() {
        let model = TinyPerson.model(.init(AvatarLook()), .game), same = model.posed(TinyPerson.rest)
        for i in model.body.positions.indices {
            XCTAssertLessThan(simd_distance(model.body.positions[i], same.positions[i]), 1e-3)
        }
        XCTAssertTrue(model.body.weights.allSatisfy { $0 >= 0 && $0 <= 1 })
        var drive = ToyFigure.Drive()
        drive.hand = [0.6, 3.6, 1.2]
        drive.twist = 0.4
        let pose = TinyPerson.pose(drive), mirrored = pose.mirrored
        XCTAssertLessThan(simd_distance(mirrored.handLeft, pose.handRight * SIMD3(1, 1, -1)), 1e-4)
        XCTAssertLessThan(simd_distance(mirrored.mirrored.head.position, pose.head.position), 1e-4)
    }

    /// What a phone draws (`Bend`) is the same triangles as `posed`, which the pictures and the other tests look at, and
    /// stays in the box RealityKit is told about.
    func testBendIsThePosedMesh() {
        var reach = ToyFigure.Drive(), run = ToyFigure.Drive(), low = ToyFigure.Drive()
        reach.hand = [1.4, 4.6, 1.4]
        reach.glove = [0.4, 1.2, -4]
        reach.touch = [1, 1]
        reach.twist = 0.6
        run.run = 1
        run.stride = 1.1
        low.crouch = 1.2
        low.lean = 0.9
        let poses = [TinyPerson.rest, TinyPerson.standing] + [reach, run, low].map { TinyPerson.pose(game: $0) }
        for (look, detail) in [(AvatarLook(shirt: 5, build: 2), TinyPerson.Detail.game), (AvatarLook(hair: 3), .close)] {
            let model = TinyPerson.model(.init(look), detail), bend = TinyPerson.Bend(model.body)
            XCTAssertEqual(bend.count, model.body.positions.count)
            XCTAssertEqual(bend.indices.count, model.body.indices.count)
            XCTAssertLessThan(bend.runs.count, 60, "too many small runs to be quick")
            XCTAssertGreaterThan(poses[2].stretchLeft, 1.2)
            XCTAssertGreaterThan(poses[2].stretchRight, 1)
            XCTAssertEqual(bend.runs.map(\.count).reduce(0, +), bend.count)
            for (i, pose) in poses.enumerated() {
                let posed = model.posed(pose)
                var places = [Float](repeating: .nan, count: bend.count * 3), facings = places
                bend.places(in: pose, into: &places)
                bend.facings(in: pose, into: &facings)
                var apart: Float = 0, turned: Float = 1, uv: Float = 0, out: Float = 0
                for (new, old) in zip(bend.indices, model.body.indices) {
                    let n = Int(new), o = Int(old)
                    let p = P(places[n * 3], places[n * 3 + 1], places[n * 3 + 2])
                    let f = P(facings[n * 3], facings[n * 3 + 1], facings[n * 3 + 2])
                    apart = max(apart, simd_distance(p, posed.positions[o]))
                    turned = min(turned, simd_dot(simd_normalize(f), posed.normals[o]))
                    uv = max(uv, simd_length(bend.uvs[n] - model.body.uvs[o]))
                    out = max(out, (TinyPerson.Bend.reach.min - p).max(), (p - TinyPerson.Bend.reach.max).max())
                }
                XCTAssertFalse(places.contains { $0.isNaN } || facings.contains { $0.isNaN }, "pose \(i)")
                XCTAssertLessThan(apart, 1e-3, "pose \(i)")
                XCTAssertGreaterThan(turned, 0.999, "pose \(i)")
                XCTAssertEqual(uv, 0, "pose \(i)")
                XCTAssertLessThanOrEqual(out, 0, "pose \(i)")
            }
        }
    }

    /// Bent over as far as anyone goes and at full stretch every way, everything stays in the box.
    func testNobodyReachesOutOfTheBox() {
        let model = TinyPerson.model(.init(AvatarLook(build: 3)), .game), box = TinyPerson.Bend.reach
        var low = P(repeating: 9), high = P(repeating: -9)
        for lean in [Float(0), 0.7, 1.5] {
            for turn in stride(from: Float(0), to: 2 * .pi, by: 0.35) {
                for height in [Float(-3), -1, 1.5, 3, 7] {
                    var drive = ToyFigure.Drive()
                    drive.lean = lean
                    drive.crouch = height < 0 ? 1.5 : 0
                    drive.touch = [1, 1]
                    drive.glove = [cos(turn) * 9, height, sin(turn) * 9]
                    drive.hand = drive.glove
                    let posed = model.posed(TinyPerson.pose(game: drive))
                    for p in posed.positions.prefix(model.body.positions.count) {
                        low = pointwiseMin(low, p)
                        high = pointwiseMax(high, p)
                    }
                }
            }
        }
        XCTAssertGreaterThan((low - box.min).min(), 0, "\(low)")
        XCTAssertGreaterThan((box.max - high).min(), 0, "\(high)")
    }

    /// A breath too small to see isn't posed again; a step is.
    func testLooksLike() {
        var drive = ToyFigure.Drive()
        let still = TinyPerson.pose(drive)
        XCTAssertTrue(still.looksLike(still))
        drive.lean = 0.001
        XCTAssertTrue(still.looksLike(TinyPerson.pose(drive)))
        drive.lean = 0.02
        XCTAssertFalse(still.looksLike(TinyPerson.pose(drive)))
        drive.lean = 0
        drive.look = 0.02
        XCTAssertFalse(still.looksLike(TinyPerson.pose(drive)))
    }

    func testRunningShoesStayOutOfTheTable() {
        let model = TinyPerson.model(.init(AvatarLook()), .game)
        let shoes = model.body.positions.indices.filter { [.sole, .shoe].contains(model.body.swatches[$0]) }
        for step in stride(from: Float(0), to: 2 * .pi, by: 0.2) {
            var drive = ToyFigure.Drive()
            drive.run = 1
            drive.stride = step
            let posed = model.posed(TinyPerson.pose(drive))
            XCTAssertGreaterThan(shoes.map { posed.positions[$0].y }.min() ?? 0, -0.06, "stride \(step)")
        }
    }

    // MARK: Paint

    func testEveryFaceIsItsOwn() {
        var seen: [String: AvatarLook] = [:]
        let colours = TinyPaint.Colours { _ in [0.9, 0.7, 0.55] }
        for part in [AvatarLook.Part.eyes, .mouth] {
            for v in 0..<part.count {
                var look = AvatarLook(brows: 1)
                look[part] = v
                if look == AvatarLook(brows: 1), part != .eyes { continue }
                let bitmap = TinyPaint.bitmap(look, colours, light: .open, size: 128)
                XCTAssertEqual(bitmap.rgba.count, 128 * 128 * 4)
                let key = bitmap.rgba.map { String($0, radix: 16) }.joined()
                XCTAssertNil(seen[key], "\(part) \(v) looks like another")
                seen[key] = look
            }
        }
    }

    /// Each vertex reads its own colour from the texture, at any size it is made.
    func testEveryPartReadsItsOwnColour() {
        for size in [128, 512] {
            let colours = TinyPaint.Colours { [Float($0.rawValue) / 20 + 0.1, 0.5, 0.2] }
            let bitmap = TinyPaint.bitmap(AvatarLook(), colours, light: .open, size: size)
            for swatch in TinyPerson.Swatch.allCases {
                let uv = TinyPaint.cell(swatch, light: 1), x = Int(uv.x * Float(size)), y = size - 1 - Int(uv.y * Float(size))
                XCTAssertEqual(Float(bitmap.rgba[(y * size + x) * 4]) / 255, colours[swatch].x, accuracy: 0.03, "\(swatch)")
            }
        }
    }
}

/// The same checks with every cut of hair on every shape of head.
final class TinyPersonSoakTests: TinyPersonTests {
    override var hairdos: [AvatarLook] {
        super.hairdos.flatMap { look in
            AvatarLook.headNames.indices.map { head in
                var look = look
                look[.head] = head
                return look
            }
        }
    }

    // Named again, because Linux doesn't find the tests a class inherits.
    override func testEveryHairdoIsCleanAndLight() { super.testEveryHairdoIsCleanAndLight() }
    override func testNothingCoversTheEyes() { super.testNothingCoversTheEyes() }
    override func testNoHairThroughAHat() { super.testNoHairThroughAHat() }
}
