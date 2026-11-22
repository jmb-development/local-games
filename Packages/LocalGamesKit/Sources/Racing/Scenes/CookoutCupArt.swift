#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// The Cookout Cup's 3D art (`RaceSceneArt` subclasses), by each scene's `art` key.
@MainActor
enum CookoutCupArt {
    static let arts: [String: RaceSceneArt.Type] = [
        CookoutCup.PatioPicnic.art: PatioPicnicArt.self,
        CookoutCup.GrillsOn.art: GrillsOnArt.self,
        CookoutCup.GardenGames.art: GardenGamesArt.self,
        CookoutCup.Dessert.art: DessertArt.self,
    ]
}

// MARK: - The backyard

/// What every Cookout Cup scene stands in: a lawn and decking under a summer sky, a plank fence with shrubs along
/// it, and the shared outdoor props (squeeze bottles, a giant hand reaching in, ants, the kettle grill). The kitchen
/// room the base builds round every scene is switched off, since the sky dome would hide it anyway.
///
/// Sizes: kitchen-kit props are in centimetres times `unit` (6 scene units a centimetre, the room's own scale), so
/// a ketchup bottle stands about 125 tall beside a 140-wide road.
@MainActor
enum CookoutKit {
    /// Scene units per centimetre for kitchen-kit props.
    static let unit: Float = 6
    /// The decking's top (the road's own sides go down to 0; a gap's pool lies at 1.2).
    static let deckY: Float = 0.8

    // MARK: Colours

    static let lawn = HexColor(0x6FA84A)
    static let skyHorizon = HexColor(0xD4EAF7)
    static let skyZenith = HexColor(0x6FAEE6)
    static let duskHorizon = HexColor(0xFFB98A)
    static let duskZenith = HexColor(0x5B5FA8)
    static let hedge = HexColor(0x4E8A3A)
    static let hedgeLight = HexColor(0x7DB356)
    static let ketchup = HexColor(0xC8261B)
    static let mustard = HexColor(0xF2B705)
    static let ant = HexColor(0x2A1A14)
    static let lemonade = HexColor(0xF7E27A)
    static let wicker = HexColor(0xC99A5B)
    static let coolerBlue = HexColor(0x2F7FC9)
    static let grillBlack = HexColor(0x26231F)
    static let sauce = HexColor(0x5A2414)
    static let coals = HexColor(0xE0592A)
    static let flameOrange = HexColor(0xFF8A2A)
    static let flameYellow = HexColor(0xFFD25A)
    static let patty = HexColor(0x6B3A22)
    static let cheese = HexColor(0xF4B63A)
    static let sausage = HexColor(0xB5523A)
    /// The tablecloth's edge, where it hangs down (red check seen from the side reads as a soft red).
    static let clothSide = KitchenPalette.ginghamRed.mixed(with: KitchenPalette.linen, amount: 0.45)

    // MARK: The yard

    /// The sky, the lawn, the decking under the circuit, and the fence and shrubs round the edge, sized from the
    /// circuit's room plan. Switches off the kitchen room and its haze, which would only show as a warm band.
    /// Without `decking` the circuit runs over the lawn itself (the road a mown path, the lawn round it rough); at
    /// `dusk` the sky is sunset.
    static func yard(_ kit: RaceSceneKit, decking: Bool = true, dusk: Bool = false) -> Entity {
        if let world = kit.root.parent {
            for child in world.children where child.name == "kitchenRoom" || child.name == "hazeCurtain" {
                Race3DScene.setEnabled(child, false)
            }
        }
        let root = Entity()
        root.name = "cookoutYard"
        let plan = RaceScenery.roomPlan(for: kit.scene.track)
        let centre = Race3DScene.world(plan.centre, y: 0)
        // An ellipse round the cloth's rectangle (not inside it), so the table's far edge stays inside the fence.
        let rx = (Float(plan.clothHalf.x) + 60) * 1.42, rz = (Float(plan.clothHalf.y) + 60) * 1.42
        let height = max(rx, rz) * 0.9

        // The sky: an unlit dome, pale at the horizon and deeper blue overhead, stretched to the yard's shape, with
        // a band of hedge green below the horizon.
        let sky = Entity()
        sky.name = "sky"
        let bands = 6
        for b in 0..<bands {
            let from = Float(b) / Float(bands) * .pi / 2, to = Float(b + 1) / Float(bands) * .pi / 2
            let colour = dusk ? duskHorizon.mixed(with: duskZenith, amount: (Double(b) + 0.5) / Double(bands))
                : skyHorizon.mixed(with: skyZenith, amount: (Double(b) + 0.5) / Double(bands))
            sky.addChild(domeBand(from: from, to: to, colour: colour))
        }
        sky.addChild(domeBand(from: -.pi / 2, to: 0, colour: hedge))
        sky.position = centre
        sky.scale = [rx, height, rz]
        root.addChild(sky)

        // The lawn: long rough grass with big yellower, darker and lusher patches a few kart lengths across
        // (`RaceSceneSurfaces.rough`), the same rough as a lawn track's verges, so only the mown path reads as road.
        let tile = 1 / RaceSceneSurfaces.roughTile
        let lawnLook = RaceSceneSurfaces.lawnMaterial(RaceSceneSurfaces.rough(lawn), key: "rough-\(lawn.rgb)",
                                                      flat: lawn.mixed(with: KitchenPalette.felt, amount: 0.35))
        let lx = rx * 1.025, lz = rz * 1.025
        if let mesh = flat([centre + [-lx, 0.3, -lz], centre + [lx, 0.3, -lz], centre + [-lx, 0.3, lz],
                            centre + [lx, 0.3, lz]], uvScale: tile) {
            root.addChild(ModelEntity(mesh: mesh, materials: [lawnLook]))
        }

        // Decking under the circuit, with world-space grain, and a darker rim where it meets the lawn.
        if decking, let bounds = kit.scene.track.bounds {
            let pad: Float = 220
            let x0 = Float(bounds.min.x) - pad, x1 = Float(bounds.max.x) + pad
            let z0 = Float(bounds.min.y) - pad, z1 = Float(bounds.max.y) + pad
            // The worktop's staves, drawn five times bigger, read as deck boards about 14 cm wide with dark gaps.
            let boards = RaceSceneSurfaces.material(.wood, base: KitchenPalette.woodLight, check: KitchenPalette.ginghamRed,
                                                    shade: -0.04)
                ?? KitchenMaterial.wood(.light, grain: true, grainRepeats: 1)
            if let mesh = flat([[x0, deckY, z0], [x1, deckY, z0], [x0, deckY, z1], [x1, deckY, z1]],
                               uvScale: 1 / (RaceSceneSurfaces.tile * 5)) {
                root.addChild(ModelEntity(mesh: mesh, materials: [boards]))
            }
            let rim = KitchenMaterial.wood(.dark)
            let w = x1 - x0, d = z1 - z0, mx = (x0 + x1) / 2, mz = (z0 + z1) / 2
            kit.part(kit.box, rim, size: [w + 32, 6, 16], at: [mx, 3, z0 - 8], in: root)
            kit.part(kit.box, rim, size: [w + 32, 6, 16], at: [mx, 3, z1 + 8], in: root)
            kit.part(kit.box, rim, size: [16, 6, d], at: [x0 - 8, 3, mz], in: root)
            kit.part(kit.box, rim, size: [16, 6, d], at: [x1 + 8, 3, mz], in: root)
        }

        // A plank fence just inside the sky: separate planks with slightly uneven tops, two rails across them on
        // the yard's side, and capped posts. All merged per material (a few draws for the whole fence).
        let fence = KitchenMaterial.wood(.dark, grain: true, grainRepeats: 2)
        let post = KitchenMaterial.wood(.dark)
        let panels = 56
        func ring(_ a: Float, _ inset: Float) -> SIMD3<Float> {
            centre + [cos(a) * (rx * 0.97 - inset), 0, sin(a) * (rz * 0.97 - inset)]
        }
        var yard = RaceBatch()
        for k in 0..<panels {
            let a = Float(k) / Float(panels) * 2 * .pi, b = Float(k + 1) / Float(panels) * 2 * .pi
            let p = ring(a, 0), q = ring(b, 0)
            let turn = simd_quatf(angle: -atan2(q.z - p.z, q.x - p.x), axis: [0, 1, 0])
            let span = simd_length(q - p)
            let planks = max(3, Int(span / 26))
            let width = span / Float(planks)
            yard.add("fence", fence) { g in
                for j in 0..<planks {
                    let at = p + (q - p) * ((Float(j) + 0.5) / Float(planks))
                    let h: Float = 222 + Float((k * 7 + j * 3) % 5) * 3
                    g.box([width - 2.4, h, 6], corner: 1.4, segments: 1,
                          place: RaceGeometry.Place(at: at + [0, h / 2, 0], turn: turn))
                }
            }
            let pi = ring(a, 7), qi = ring(b, 7)
            yard.add("post", post) { g in
                for y in [55, 180] as [Float] {
                    g.box([simd_length(qi - pi) + 2, 12, 5], corner: 1.5, segments: 1,
                          place: RaceGeometry.Place(at: (pi + qi) * 0.5 + [0, y, 0], turn: turn))
                }
                g.box([14, 250, 14], corner: 2, segments: 1, place: RaceGeometry.Place(at: p + [0, 125, 0]))
                g.box([19, 6, 19], corner: 2, segments: 1, place: RaceGeometry.Place(at: p + [0, 252, 0]))
            }
        }
        // Shrubs in front of it: each a clump of three to five rounded masses in mixed greens (the biggest at the
        // back), some in flower, so the fence line reads as a planted border rather than a row of balls.
        let greens = [hedge, hedgeLight, hedge.mixed(with: KitchenPalette.felt, amount: 0.4)]
        let blooms = [KitchenPalette.chalk, KitchenPalette.butter,
                      KitchenPalette.glazes[2].mixed(with: KitchenPalette.ceramic, amount: 0.3)]
        var rng = TrackRandom(seed: 0xC0_0C0E)
        let shrubs = 40
        for k in 0..<shrubs {
            let a = (Float(k) + Float(rng.unit()) * 0.6) / Float(shrubs) * 2 * .pi
            let r = Float(rng.double(70...140))
            let base = ring(a, r * 0.8)
            let inward = -SIMD3<Float>(cos(a), 0, sin(a)), along = SIMD3<Float>(-sin(a), 0, cos(a))
            let lumps = 3 + rng.int(0...2)
            for m in 0..<lumps {
                let size: Float = m == 0 ? r : r * Float(rng.double(0.45...0.75))
                let across: Float = m == 0 ? 0 : Float(rng.double(-0.95...0.95)) * r
                let forward: Float = m == 0 ? 0 : Float(rng.double(0.2...0.6)) * r
                let at: SIMD3<Float> = base + along * across + inward * forward
                let tone = (k + m) % greens.count
                yard.add("leaf\(tone)", KitchenMaterial.matteFood(greens[tone])) { g in
                    g.sphere(radius: 1, segments: 14, rings: 9,
                             place: RaceGeometry.Place(at: at + [0, size * 0.5, 0], scale: [size, size * 0.8, size]))
                }
            }
            guard k % 3 == 0 else { continue }
            let bloom = (k / 3) % blooms.count
            yard.add("bloom\(bloom)", KitchenMaterial.matteFood(blooms[bloom])) { g in
                for _ in 0..<7 {
                    let t = Float(rng.unit()) * 2 * .pi, up = Float(rng.double(0.25...0.9))
                    let sideways: SIMD3<Float> = along * (cos(t) * 0.9)
                    let out: SIMD3<Float> = inward * (0.4 + abs(sin(t)) * 0.6)
                    let dir = simd_normalize(sideways + out + SIMD3<Float>(0, up * 1.4, 0))
                    let reach = SIMD3<Float>(r, r * 0.8, r) * 0.97
                    let at: SIMD3<Float> = base + SIMD3<Float>(0, r * 0.5, 0) + dir * reach
                    g.sphere(radius: 6, segments: 8, rings: 5, place: RaceGeometry.Place(at: at))
                }
            }
        }
        // Grass tufts and a few daisies in clumps along the fence's foot and out across the lawn's edge, never near
        // the circuit (or the decking).
        let profile = GraphicsSettings.profile
        let rail = Double(RaceTrackShape.railInner(halfWidth: kit.course.track.halfWidth))
        let deckBounds = kit.scene.track.bounds
        func clearOfCircuit(_ p: SIMD3<Float>) -> Bool {
            if decking, let b = deckBounds {
                let pad = 260.0
                if Double(p.x) > b.min.x - pad, Double(p.x) < b.max.x + pad,
                   Double(p.z) > b.min.y - pad, Double(p.z) < b.max.y + pad { return false }
            }
            // On a lawn track the tufts come right up to the rails (the rough); round decking they stay out by the fence.
            return abs(kit.scene.track.lateralOffset(of: Vec2(Double(p.x), Double(p.z)))) > rail + (decking ? 160 : 40)
        }
        let tuftTones = [hedge.mixed(with: lawn, amount: 0.3), hedgeLight]
        for c in 0..<profile.props(decking ? 70 : 180) {
            let a = Float(rng.unit()) * 2 * .pi
            // Round decking, along the fence; on a lawn track, anywhere out across the lawn.
            let centreOfClump = decking ? ring(a, Float(rng.double(30...320)))
                : ring(a, Float(rng.double(30...Double(min(rx, rz) * 0.9))))
            guard clearOfCircuit(centreOfClump) else { continue }
            let count = 3 + rng.int(0...4)
            for t in 0..<count {
                let at = centreOfClump + [Float(rng.double(-26...26)), 0.3, Float(rng.double(-26...26))]
                let tone = (c + t) % tuftTones.count
                let height = Float(rng.double(10...18))
                yard.add("tuft\(tone)", KitchenMaterial.matteFood(tuftTones[tone])) { g in
                    for blade in 0..<3 {
                        let lean = simd_quatf(angle: Float(blade) * 2.1 + a, axis: [0, 1, 0])
                            * simd_quatf(angle: 0.28, axis: [1, 0, 0])
                        g.cone(radius: 2.2, height: height, segments: 5,
                               place: RaceGeometry.Place(at: at + lean.act([0, height / 2, 0]), turn: lean))
                    }
                }
            }
            if c % 4 == 0 {
                let at = centreOfClump + [Float(rng.double(-20...20)), 0.3, Float(rng.double(-20...20))]
                yard.add("daisy", KitchenMaterial.matteFood(KitchenPalette.chalk)) { g in
                    g.cylinder(radius: 4.5, height: 1, segments: 10, place: RaceGeometry.Place(at: at + [0, 6, 0]))
                }
                yard.add("daisyMiddle", KitchenMaterial.matteFood(KitchenPalette.butter)) { g in
                    g.sphere(radius: 1.8, segments: 8, rings: 4, place: RaceGeometry.Place(at: at + [0, 7, 0]))
                }
                yard.add("tuft0", KitchenMaterial.matteFood(tuftTones[0])) { g in
                    g.cylinder(radius: 0.8, height: 6, segments: 5, place: RaceGeometry.Place(at: at + [0, 3, 0]))
                }
            }
        }
        yard.add(to: root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// One band of the sky dome (unit radius; the caller scales it), seen from inside.
    private static func domeBand(from: Float, to: Float, colour: HexColor) -> ModelEntity {
        let steps = 4
        var profile: [SIMD2<Float>] = []
        for k in 0...steps {
            let a = to - (to - from) * Float(k) / Float(steps)
            profile.append(SIMD2<Float>(cos(a), sin(a)))
        }
        return KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 40), KitchenMaterial.unlit(colour),
                                  name: "skyBand")
    }

    // MARK: Meshes

    /// An upward-facing quad (corners in the order near-left, near-right, far-left, far-right) with world-space
    /// texture coordinates (x and z times `uvScale`), so tiled cloth or grain lines up with the road's.
    static func flat(_ c: [SIMD3<Float>], uvScale: Float) -> MeshResource? {
        guard c.count == 4 else { return nil }
        var indices: [UInt32] = []
        for (a, b, d) in [(0, 1, 2), (1, 3, 2)] as [(Int, Int, Int)] {
            // Wound so the face points up whichever way round the corners were given.
            let up = simd_cross(c[b] - c[a], c[d] - c[a]).y > 0
            indices += up ? [UInt32(a), UInt32(b), UInt32(d)] : [UInt32(a), UInt32(d), UInt32(b)]
        }
        var descriptor = MeshDescriptor(name: "cookoutFlat")
        descriptor.positions = MeshBuffers.Positions(c)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(c.map { SIMD2<Float>($0.x, $0.z) * uvScale })
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    // MARK: Where things go

    /// The road's height above the deck top at a lap fraction.
    static func roadHeight(_ kit: RaceSceneKit, at fraction: Double) -> Float {
        Float(kit.course.roadHeight(atDistance: (fraction - floor(fraction)) * kit.scene.lapLength))
    }

    /// Frame segment `i`'s middle as a lap fraction.
    static func fraction(_ kit: RaceSceneKit, segment i: Int) -> Double {
        let f = kit.frame
        let a = f.along[i], b = i + 1 < f.count ? f.along[i + 1] : f.lap
        return (a + b) / 2 / max(f.lap, 1)
    }

    /// True when lap fraction `x` is between `from` and `to` going forward (wrapping past the start).
    static func between(_ x: Double, _ from: Double, _ to: Double) -> Bool {
        let x = x - floor(x), a = from - floor(from), b = to - floor(to)
        return a <= b ? (x >= a && x < b) : (x >= a || x < b)
    }

    /// The frame segments whose middles are in any of `ranges` (lap fractions).
    static func segments(_ kit: RaceSceneKit, in ranges: [(from: Double, to: Double)]) -> Set<Int> {
        Set((0..<kit.frame.count).filter { i in
            let x = fraction(kit, segment: i)
            return ranges.contains { between(x, $0.from, $0.to) }
        })
    }

    /// A flat slab beside the road on `keep`'s segments, following the road (and its heights) between lateral
    /// offsets `inner` and `outer`, its top `drop` below the road's, with a side down to the decking at `outer`.
    static func slab(_ kit: RaceSceneKit, segments keep: Set<Int>, inner: Double, outer: Double, drop: Float = 0.3,
                     top: any RealityKit.Material, side: any RealityKit.Material, uvScale: Float = 1 / 160) -> Entity {
        let root = Entity()
        let f = kit.frame
        let height = Race3DScene.deckTop - drop
        if let mesh = Race3DScene.strip(f.points, f.rights, from: min(inner, outer), to: max(inner, outer), y: height,
                                        heights: f.heights, segments: { keep.contains($0) }, uvScale: uvScale) {
            root.addChild(ModelEntity(mesh: mesh, materials: [top]))
        }
        if let mesh = Race3DScene.wallMesh(f.points, f.rights, offset: outer, height: height, heights: f.heights,
                                           from: 0, only: { keep.contains($0) }) {
            root.addChild(ModelEntity(mesh: mesh, materials: [side]))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A vertical panel standing on the decking from `a` to `b` (world points; their y is ignored), `top` high.
    @discardableResult
    static func panel(_ kit: RaceSceneKit, from a: SIMD3<Float>, to b: SIMD3<Float>, top: Float, thickness: Float = 3,
                      material: any RealityKit.Material, in parent: Entity) -> ModelEntity {
        let flatA = SIMD3<Float>(a.x, 0, a.z), flatB = SIMD3<Float>(b.x, 0, b.z)
        let turn = simd_quatf(angle: -atan2(flatB.z - flatA.z, flatB.x - flatA.x), axis: [0, 1, 0])
        return kit.part(kit.box, material, size: [simd_length(flatB - flatA), top, thickness],
                        at: (flatA + flatB) * 0.5 + [0, top / 2, 0], in: parent, turn: turn)
    }

    // MARK: Props

    /// A squeeze bottle (ketchup, mustard) about 21 cm tall, standing on its base, nozzle up: a glossy body with a
    /// cream label band and a cap with a pointed nozzle.
    static func squeezeBottle(_ colour: HexColor, cap: HexColor) -> Entity {
        let u = unit
        let root = Entity()
        let body: [SIMD2<Float>] = [[0, 0], [3.0, 0], [3.3, 0.4], [3.4, 6], [3.3, 13], [2.8, 15], [1.9, 16.2],
                                    [0, 16.2]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: body.map { $0 * u }, segments: 28),
                                         KitchenMaterial.glazedFood(colour), name: "body"))
        let label: [SIMD2<Float>] = [[3.42, 5.5], [3.47, 5.6], [3.47, 11.4], [3.42, 11.5]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: label.map { $0 * u }, segments: 28),
                                         KitchenMaterial.matteFood(KitchenPalette.chalk), name: "label"))
        let capProfile: [SIMD2<Float>] = [[0, 15.8], [2.0, 15.8], [2.1, 16.2], [2.1, 18.2], [1.2, 18.6], [0.6, 20.4],
                                          [0.25, 21.2], [0, 21.2]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: capProfile.map { $0 * u }, segments: 20),
                                         KitchenMaterial.toyPaint(cap), name: "cap"))
        return root
    }

    /// A giant hand reaching down from above: its origin at the fingertips, the fingers side by side across z, the
    /// palm facing -x, the forearm and a red-check shirt cuff going up out of the picture.
    static func hand(_ kit: RaceSceneKit) -> Entity {
        let root = Entity()
        root.name = "giantHand"
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin)
        let nail = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xFFFFFF), amount: 0.4))
        for k in 0..<4 {
            let z = (Float(k) - 1.5) * 26
            let length: Float = k == 0 || k == 3 ? 78 : 92
            kit.part(kit.roundBox, skin, size: [26, length, 23], at: [4, length / 2, z], in: root,
                     turn: simd_quatf(angle: 0.12, axis: [0, 0, 1]))
            kit.part(kit.roundBox, nail, size: [6, 14, 16], at: [-8, 9, z], in: root)
        }
        // The palm and the back of the hand.
        kit.part(kit.roundBox, skin, size: [44, 120, 112], at: [10, 140, 0], in: root)
        // The thumb, round the front of the palm.
        kit.part(kit.roundBox, skin, size: [26, 80, 26], at: [-22, 110, 62], in: root,
                 turn: simd_quatf(angle: -0.5, axis: [1, 0, 0]))
        // The wrist and forearm, and a shirt cuff.
        kit.part(kit.cylinder, skin, size: [46, 340, 40], at: [12, 360, 0], in: root)
        kit.part(kit.cylinder, KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 3),
                 size: [58, 300, 52], at: [12, 620, 0], in: root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// An ant about 2 cm long, facing +x, standing on its origin; `crumb` puts a crumb of cookie on its back.
    static func ant(_ kit: RaceSceneKit, crumb: Bool) -> Entity {
        let root = Entity()
        let shell = KitchenMaterial.glazedFood(ant)
        kit.part(kit.sphere, shell, size: [2, 1.7, 1.7], at: [6, 4.5, 0], in: root)       // head
        kit.part(kit.sphere, shell, size: [1.8, 1.5, 1.4], at: [2.5, 4.2, 0], in: root)   // thorax
        kit.part(kit.sphere, shell, size: [3.4, 2.5, 2.4], at: [-2.5, 4.8, 0], in: root)  // abdomen
        let leg = KitchenMaterial.matteFood(ant)
        for side in [-1.0, 1.0] as [Float] {
            for k in 0..<3 {
                kit.part(kit.box, leg, size: [0.8, 0.8, 5], at: [Float(k) * 1.5 + 1, 2.4, side * 2.2], in: root,
                         turn: simd_quatf(angle: side * 0.6, axis: [1, 0, 0]))
            }
            // Feelers.
            kit.part(kit.box, leg, size: [4, 0.5, 0.5], at: [8.5, 6.5, side * 1], in: root,
                     turn: simd_quatf(angle: 0.6, axis: [0, 0, 1]) * simd_quatf(angle: side * 0.4, axis: [0, 1, 0]))
        }
        if crumb {
            kit.part(kit.roundBox, KitchenMaterial.matteFood(KitchenPalette.cookie), size: [5, 4, 5],
                     at: [2.5, 8, 0], in: root, turn: simd_quatf(angle: 0.4, axis: [0, 1, 0]))
        }
        return root
    }

    /// A kettle grill about 57 cm across and 95 cm tall with its lid on (cold: before anyone lights it): a black
    /// enamel bowl on three legs with two wheels, the domed lid with a vent and a wooden handle. Origin on the
    /// ground under its middle.
    static func kettleGrill() -> Entity {
        let u = unit
        let root = Entity()
        root.name = "kettleGrill"
        let enamel = KitchenMaterial.enamel(tint: grillBlack)
        let steel = KitchenMaterial.steelBrushed
        // Everything in cm, scaled by `u`.
        let rim: Float = 70
        let bowl: [SIMD2<Float>] = [[0, rim - 26], [10, rim - 25], [19, rim - 21], [25, rim - 14], [28.5, rim - 5],
                                    [28.5, rim], [0, rim]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: bowl.map { $0 * u }, segments: 36), enamel,
                                         name: "bowl"))
        let lid: [SIMD2<Float>] = [[28.6, rim], [28, rim + 6], [25, rim + 13], [19, rim + 18.5], [10, rim + 21.5],
                                   [0, rim + 22.2]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: lid.map { $0 * u }, segments: 36), enamel,
                                         name: "lid"))
        let vent = ModelEntity(mesh: .generateCylinder(height: 1 * u, radius: 4 * u), materials: [steel])
        vent.position = [0, (rim + 22.4) * u, 0]
        root.addChild(vent)
        let handle = ModelEntity(mesh: .generateBox(size: [14 * u, 2.4 * u, 3 * u], cornerRadius: 1.2 * u),
                                 materials: [KitchenMaterial.wood(.dark)])
        handle.position = [9 * u, (rim + 21) * u, 0]
        root.addChild(handle)
        // A steel band where bowl meets lid.
        let band = ModelEntity(mesh: .generateCylinder(height: 1.2 * u, radius: 28.9 * u), materials: [steel])
        band.position = [0, rim * u, 0]
        root.addChild(band)
        // Three legs splayed out to the ground, and two wheels on one of them.
        for k in 0..<3 {
            let a = Float(k) / 3 * 2 * .pi + 0.4
            let foot = SIMD3<Float>(cos(a) * 30, 0, sin(a) * 30) * u
            let hip = SIMD3<Float>(cos(a) * 17, rim - 20, sin(a) * 17) * u
            let leg = ModelEntity(mesh: .generateCylinder(height: simd_length(hip - foot), radius: 1.3 * u),
                                  materials: [steel])
            leg.position = (foot + hip) * 0.5
            leg.orientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(hip - foot))
            root.addChild(leg)
        }
        let wheelAngle: Float = 0.4 + 4 * .pi / 3
        let axle = SIMD3<Float>(cos(wheelAngle) * 30, 8, sin(wheelAngle) * 30) * u
        let across = SIMD3<Float>(-sin(wheelAngle), 0, cos(wheelAngle))
        for side in [-1.0, 1.0] as [Float] {
            let wheel = ModelEntity(mesh: .generateCylinder(height: 3 * u, radius: 8 * u),
                                    materials: [KitchenMaterial.rubber])
            wheel.position = axle + across * side * 6 * u
            wheel.orientation = simd_quatf(from: [0, 1, 0], to: across)
            root.addChild(wheel)
        }
        RaceSceneDressing.ground(root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A drinking glass about 14 cm tall of `colour` drink (lemonade) with a lemon slice on the rim. Origin at its
    /// base. Children: "glass", "drink", "lemon".
    static func glass(_ colour: HexColor) -> Entity {
        let u = unit
        let root = Entity()
        let wall: [SIMD2<Float>] = [[0, 0], [3.3, 0], [3.5, 0.3], [4.2, 14], [3.95, 14], [3.3, 1.2], [0, 1.2]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: wall.map { $0 * u }, segments: 28),
                                         KitchenMaterial.glass, name: "glass"))
        let drink: [SIMD2<Float>] = [[0, 1.2], [3.25, 1.2], [3.85, 10.5], [0, 10.5]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: drink.map { $0 * u }, segments: 24),
                                         KitchenMaterial.glazedFood(colour, opacity: 0.85), name: "drink"))
        let lemon = KitchenProps.model(.generateCylinder(height: 0.5 * u, radius: 2.2 * u),
                                       KitchenMaterial.matteFood(HexColor(0xF6DC4A)), name: "lemon")
        lemon.position = [4.0 * u, 13.5 * u, 0]
        lemon.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        root.addChild(lemon)
        return root
    }

    /// A burger patty about 10 cm across on the grill, browned with grill marks (or raw and pink), with a slice of
    /// cheese melting over it if `cheese`; its origin at the bottom middle.
    static func burger(_ kit: RaceSceneKit, cheese: Bool, raw: Bool = false) -> Entity {
        let u = unit
        let root = Entity()
        let meat = raw ? HexColor(0xC2575A) : patty
        let profile: [SIMD2<Float>] = [[0, 0], [4.6, 0], [5.0, 0.5], [5.1, 1.4], [4.7, 2.0], [0, 2.1]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile.map { $0 * u }, segments: 24),
                                         KitchenMaterial.matteFood(meat), name: "patty"))
        if !raw {
            for k in 0..<3 {
                kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0x2A1810)),
                         size: [0.5 * u, 0.12 * u, 8.6 * u], at: [Float(k - 1) * 2.4 * u, 2.1 * u, 0], in: root)
            }
        }
        if cheese {
            kit.part(kit.box, KitchenMaterial.glazedFood(CookoutKit.cheese), size: [7 * u, 0.2 * u, 7 * u],
                     at: [0, 2.15 * u, 0], in: root, turn: simd_quatf(angle: .pi / 4, axis: [0, 1, 0]))
        }
        return root
    }

    /// A hot dog sausage about 15 cm long lying along x, its origin at the bottom middle: browned with char marks,
    /// or pink and raw in its pack.
    static func hotDog(_ kit: RaceSceneKit, raw: Bool = false) -> Entity {
        let u = unit
        let root = Entity()
        let skin = KitchenMaterial.glazedFood(raw ? HexColor(0xD88470) : sausage)
        let r: Float = 1.3 * u
        kit.part(kit.cylinder, skin, size: [r, 12 * u, r], at: [0, r, 0], in: root,
                 turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        for end in [-1.0, 1.0] as [Float] {
            kit.part(kit.sphere, skin, size: [r, r, r], at: [end * 6 * u, r, 0], in: root)
        }
        if !raw {
            for k in 0..<4 {
                kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0x3A1A10)), size: [0.4 * u, 0.3 * u, 1.6 * u],
                         at: [(Float(k) - 1.5) * 2.8 * u, 2 * r - 0.05 * u, 0], in: root,
                         turn: simd_quatf(angle: 0.5, axis: [0, 1, 0]))
            }
        }
        return root
    }

    /// A terracotta planter about 30 cm across with a mound of herbs in it. Origin on the ground.
    static func planter(_ kit: RaceSceneKit, seed: Int) -> Entity {
        let u = unit
        let root = Entity()
        let pot: [SIMD2<Float>] = [[0, 0], [11, 0], [15, 22], [16, 22], [16, 25], [14.5, 25], [14.5, 22], [0, 22]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: pot.map { $0 * u }, segments: 28),
                                         KitchenMaterial.matteFood(KitchenPalette.terracottaPot), name: "pot"))
        let leaf = KitchenMaterial.matteFood(seed % 2 == 0 ? KitchenPalette.leaf : hedge)
        var rng = TrackRandom(seed: UInt64(seed) &* 0x9E37 &+ 7)
        for _ in 0..<7 {
            let a = Float(rng.unit()) * 2 * .pi, r = Float(rng.double(0...8))
            let s = Float(rng.double(6...10)) * u
            kit.part(kit.sphere, leaf, size: [s, s * 0.8, s], at: [cos(a) * r * u, 24 * u + s * 0.4, sin(a) * r * u],
                     in: root)
        }
        RaceSceneDressing.ground(root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A half ring of `pieces` round boxes, `radius` across, standing in the y-z plane with its feet at z = ±radius
    /// (a basket handle over the road, when placed with the road's turn).
    static func arch(_ kit: RaceSceneKit, radius: Float, thickness: Float, pieces: Int,
                     material: any RealityKit.Material) -> Entity {
        let root = Entity()
        for k in 0..<pieces {
            let a0 = Float(k) / Float(pieces) * .pi, a1 = Float(k + 1) / Float(pieces) * .pi
            let p0 = SIMD3<Float>(0, sin(a0) * radius, cos(a0) * radius)
            let p1 = SIMD3<Float>(0, sin(a1) * radius, cos(a1) * radius)
            kit.part(kit.roundBox, material, size: [thickness, thickness, simd_length(p1 - p0) + thickness * 0.4],
                     at: (p0 + p1) * 0.5, in: root, turn: simd_quatf(from: [0, 0, 1], to: simd_normalize(p1 - p0)))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }
}

// MARK: - Squirts and ants

/// A squeeze bottle squirting a puddle onto the road (a hazard's model, in the hazard's frame: +x along the road,
/// +z to its right). The bottle stands off the road on the table; through the warning a giant hand comes down and
/// grips it, tips it toward the road and shakes it; while the hazard acts a stream arcs out and a puddle spreads
/// where the warning shadow was; at the end the hand stands it back up and goes.
@MainActor
final class SquirtRig {
    let root: Entity
    private let bottle: Entity
    private let hand: Entity
    private let puddle: Entity
    private let puddleSize: SIMD3<Float>
    private let stream: [Entity]
    /// Where the bottle stands across the road from the puddle, and which way the road is from it (+1: +z).
    private let bottleZ: Float
    private let side: Float
    private let nozzle: Float = 21 * CookoutKit.unit

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap, colour: HexColor, cap: HexColor, bottleLateral: Double) {
        let z = Float(bottleLateral - trap.hazard.lateral)
        let toward: Float = z < 0 ? 1 : -1
        let madeBottle = CookoutKit.squeezeBottle(colour, cap: cap)
        madeBottle.position = [0, -0.3, z]
        let madeHand = CookoutKit.hand(kit)
        // Behind the bottle (away from the road), palm toward it.
        madeHand.orientation = simd_quatf(angle: toward * .pi / 2, axis: [0, 1, 0])
        let sauce = KitchenMaterial.glazedFood(colour)
        // The puddle: a round pool of the sauce with a raised rim, glints and drips (`RaceSpill`), built at its full
        // size and stretched to the hazard's footprint as it spreads.
        let length = Float(trap.hazard.halfLength) * 0.95, across = Float(trap.hazard.halfWidth) * 0.95
        let radius = max(length, across, 1)
        let madePuddle = RaceSpill.pool(radius: radius, kind: colour == KitchenPalette.chocolate ? .chocolate : .sauce,
                                        colour: colour, seed: Int(trap.distance.rounded()))
        let size = SIMD3<Float>(length / radius, 1, across / radius)
        madePuddle.scale = size
        madePuddle.position = [0, 0.35, 0]
        let drop = MeshResource.generateSphere(radius: 5)
        let drops = (0..<8).map { _ in ModelEntity(mesh: drop, materials: [sauce]) as Entity }

        root = Entity()
        bottle = madeBottle
        hand = madeHand
        puddle = madePuddle
        puddleSize = size
        stream = drops
        bottleZ = z
        side = toward
        root.addChild(bottle)
        root.addChild(hand)
        root.addChild(puddle)
        for d in stream { root.addChild(d) }
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    /// Where everything is at a moment of the hazard's cycle.
    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        let gripY: Float = 60, highY: Float = 560
        var handY = highY, tilt: Float = 0, squeeze: Float = 0, grow: Float = 0
        var flowing = false
        switch phase {
        case .idle:
            break
        case .warning:
            // Down to the bottle through the first half, then tipping it toward the road, shaking it at the end.
            let down = min(1, t / 0.5)
            handY = highY + (gripY - highY) * down * down * (3 - 2 * down)
            let tip = max(0, (t - 0.5) / 0.5)
            tilt = 1.1 * tip * tip * (3 - 2 * tip)
            if t > 0.75 { tilt += sin(Float(time) * 40) * 0.06 }
        case .acting:
            handY = gripY
            tilt = 1.1
            flowing = t < 0.7
            squeeze = flowing ? 0.1 * (0.5 + 0.5 * sin(Float(time) * 18)) : 0
            grow = min(1, 0.3 + t * 2)
            if t > 0.8 {
                // Stood back up, the hand going.
                let back = (t - 0.8) / 0.2
                tilt = 1.1 * (1 - back)
                handY = gripY + (highY - gripY) * back * back
            }
        }
        bottle.orientation = simd_quatf(angle: side * tilt, axis: [1, 0, 0])
        bottle.scale = [1 + squeeze, 1 - squeeze * 0.5, 1 + squeeze]
        // The hand rides with the bottle as it tips.
        let grip = SIMD3<Float>(0, cos(tilt) * 0.55 * nozzle, bottleZ + side * sin(tilt) * 0.55 * nozzle)
        hand.position = [0, max(grip.y, 20) + (handY - gripY), grip.z - side * 30]
        Race3DScene.setEnabled(hand, handY < highY - 1)
        Race3DScene.setEnabled(puddle, grow > 0)
        if grow > 0 { puddle.scale = [puddleSize.x * grow, puddleSize.y, puddleSize.z * grow] }
        // The stream: drops along an arc from the nozzle (where the tipped bottle points) to the puddle.
        let tip = SIMD3<Float>(0, cos(tilt) * nozzle, bottleZ + side * sin(tilt) * nozzle)
        let end = SIMD3<Float>(0, 1, 0)
        let flow = Float((time * 5).truncatingRemainder(dividingBy: 1))
        for (k, drop) in stream.enumerated() {
            Race3DScene.setEnabled(drop, flowing)
            guard flowing else { continue }
            let u = min(1, (Float(k) + flow) / Float(stream.count))
            let p = tip + (end - tip) * u
            drop.position = [p.x, p.y + sin(u * .pi) * 40, p.z]
        }
    }
}

/// A column of ants marching across the road with crumbs (a hazard's model, in the hazard's frame): two files come
/// in from the road's edge through the warning, fill the hazard's width while it acts and march off the other way
/// at the end.
@MainActor
final class AntRig {
    let root: Entity
    private let ants: [Entity]
    private let halfWidth: Float
    private let spacing: Float
    /// Which way they march across the road (+1: toward the right of travel).
    private let way: Float

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let half = Float(trap.hazard.halfWidth), gap: Float = 18
        // From the nearer road edge.
        let direction: Float = trap.hazard.lateral > 0 ? -1 : 1
        let perFile = Int((2 * half) / gap) + 2
        let made = (0..<perFile * 2).map { k -> Entity in
            let a = CookoutKit.ant(kit, crumb: k % 3 == 1)
            // Bigger than life, so they read from a kart; facing the way they march.
            a.scale = [1.3, 1.3, 1.3]
            a.orientation = simd_quatf(angle: direction > 0 ? -.pi / 2 : .pi / 2, axis: [0, 1, 0])
            return a
        }
        root = Entity()
        ants = made
        halfWidth = half
        spacing = gap
        way = direction
        for a in ants { root.addChild(a) }
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        let travel = 2 * halfWidth + spacing * 2
        let shift: Float
        switch phase {
        case .idle:
            for a in ants { Race3DScene.setEnabled(a, false) }
            return
        case .warning:
            shift = -(1 - t) * travel
        case .acting:
            shift = t > 0.75 ? (t - 0.75) / 0.25 * travel : 0
        }
        let march = Float((time * 20).truncatingRemainder(dividingBy: Double(spacing)))
        let perFile = ants.count / 2
        for (k, a) in ants.enumerated() {
            let file = k / perFile, i = k % perFile
            let z = -halfWidth - spacing + Float(i) * spacing + march + shift + (file == 1 ? spacing / 2 : 0)
            let inside = z >= -halfWidth - 2 && z <= halfWidth + 2
            Race3DScene.setEnabled(a, inside)
            guard inside else { continue }
            let bob = abs(sin(Float(time) * 14 + Float(k))) * 0.8
            a.position = [file == 0 ? -6 : 6, bob, z * way]
        }
    }
}

// MARK: - 1. Patio Picnic

/// The picnic table on the patio: a red-check tablecloth along the start straight with the picnic laid out on it
/// (plates, bread, a bowl of tomatoes, the lemonade), the ketchup and mustard of the chicane, the cloth hanging off
/// the end, planters along the decking, the cooler with its lid open, the bench, the picnic basket's handles over
/// the road, and the kettle grill in the middle of the yard with its lid on (it's lit in the next race).
@MainActor
final class PatioPicnicArt: RaceSceneArt {
    private typealias P = CookoutCup.PatioPicnic
    private var squirts: [ObjectIdentifier: SquirtRig] = [:]
    private var antRigs: [ObjectIdentifier: AntRig] = [:]
    // The lemonade.
    private var glass: Entity?
    private var glassDrink: Entity?
    private var glassHand: Entity?
    private var spill: Entity?
    private var glassBase = SIMD3<Float>()
    private var glassTurn = simd_quatf(angle: 0, axis: [0, 1, 0])

    override func build(in kit: RaceSceneKit) {
        let u = CookoutKit.unit
        kit.root.addChild(CookoutKit.yard(kit))
        let props = Entity()
        props.name = "patioPicnic"
        kit.root.addChild(props)
        let f = kit.frame

        // The table: a red-check cloth out to the left of the road along the table's length, hanging to the decking
        // at its far edge. Round the chicane the road's left is the inside of its bends, so there the table is a
        // flat sheet instead (a strip that far out would fold over itself).
        let check = KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 4)
        let side = KitchenMaterial.matteFood(CookoutKit.clothSide)
        let chicane = (from: 0.074, to: 0.166)
        let tableSegments = CookoutKit.segments(kit, in: [P.tableTop])
            .subtracting(CookoutKit.segments(kit, in: [chicane]))
        props.addChild(CookoutKit.slab(kit, segments: tableSegments, inner: -140, outer: -420, top: check, side: side))
        let tableY = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: 0.12) - 0.8
        let west = kit.roadPoint(at: chicane.from, lateral: -140), east = kit.roadPoint(at: chicane.to, lateral: -140)
        let north = kit.roadPoint(at: 0.0, lateral: -420).z
        let south = kit.roadPoint(at: 0.12, lateral: -141).z
        let x0 = min(west.x, east.x), x1 = max(west.x, east.x)
        if let mesh = CookoutKit.flat([[x0, tableY, north], [x1, tableY, north], [x0, tableY, south],
                                       [x1, tableY, south]], uvScale: 1 / 160) {
            props.addChild(ModelEntity(mesh: mesh, materials: [check]))
        }
        CookoutKit.panel(kit, from: [x0, 0, north], to: [x1, 0, north], top: tableY, material: side, in: props)
        // The table's two ends, where the cloth hangs down.
        for fraction in [P.tableTop.from, P.tableTop.to] {
            CookoutKit.panel(kit, from: kit.roadPoint(at: fraction, lateral: -140),
                             to: kit.roadPoint(at: fraction, lateral: -420),
                             top: Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: fraction) - 0.3,
                             material: side, in: props)
        }

        // The picnic laid out on the table (clear of the bottles and the lemonade).
        let spread: [(at: Double, lateral: Double, make: () -> Entity)] = [
            (0.905, -290, { KitchenProps.plate(unit: u) }),
            (0.905, -290, { KitchenProps.breadLoaf(unit: u) }),
            (0.975, -300, { KitchenProps.bowl(unit: u, tint: KitchenPalette.glazes[1]) }),
            (0.021, -230, { KitchenProps.mug(unit: u, tint: KitchenPalette.glazes[0]) }),
            (0.036, -340, { KitchenProps.plate(unit: u, tint: KitchenPalette.glazes[3]) }),
            (0.180, -320, { KitchenProps.bowl(unit: u, tint: KitchenPalette.glazes[2]) }),
            (0.193, -250, { KitchenProps.cookie(unit: u) }),
            (0.232, -330, { KitchenProps.plate(unit: u) }),
            (0.262, -260, { KitchenProps.lemon(unit: u) }),
            (0.278, -300, { KitchenProps.teacup(unit: u, tint: KitchenPalette.glazes[1]) }),
        ]
        for item in spread {
            kit.place(RaceSceneDressing.ground(item.make()), at: item.at, lateral: item.lateral, up: -0.3,
                      turn: Float(item.at * 37).truncatingRemainder(dividingBy: 6.28))
        }
        // Cherry tomatoes in the blue bowl, cookies on the green plate.
        let bowlCentre = kit.roadPoint(at: 0.975, lateral: -300, up: 3 * u)
        for k in 0..<5 {
            let a = Float(k) / 5 * 2 * .pi
            let tomato = KitchenProps.cherryTomato(unit: u)
            tomato.position = bowlCentre + [cos(a) * 3 * u, 0, sin(a) * 3 * u]
            props.addChild(tomato)
        }
        for k in 0..<3 {
            kit.place(KitchenProps.cookie(unit: u), at: 0.036, lateral: -340 + Double(k - 1) * 30, up: 1 * u + Float(k))
        }

        // The lemonade, beside the stretch it spills over, and the puddle it leaves.
        let made = CookoutKit.glass(CookoutKit.lemonade)
        kit.place(made, at: P.cup, lateral: -230, up: -0.3)
        glass = made
        glassDrink = made.children.first { $0.name == "drink" }
        glassBase = made.position
        glassTurn = made.orientation
        let hand = CookoutKit.hand(kit)
        props.addChild(hand)
        Race3DScene.setEnabled(hand, false)
        glassHand = hand
        // The spilt lemonade: a pale, glossy, fizzing spill with an organic edge (`RaceSpill`), not a band.
        let puddle = RaceSpill.road(kit, from: P.spill.from, to: P.spill.to, halfWidth: 62, lateral: -6,
                                    kind: .lemonade, colour: CookoutKit.lemonade, seed: 12, lift: 0.4,
                                    reach: kit.course.track.halfWidth - 1)
        props.addChild(puddle)
        Race3DScene.setEnabled(puddle, false)
        spill = puddle

        // Planters along the decking, either side of the ants.
        let planters: [(at: Double, lateral: Double)] = [(0.385, -215), (0.405, 215), (0.44, -215), (0.465, 215),
                                                         (0.49, -215)]
        for (k, spot) in planters.enumerated() {
            var p = kit.roadPoint(at: spot.at, lateral: spot.lateral)
            p.y = CookoutKit.deckY
            let planter = CookoutKit.planter(kit, seed: k)
            planter.position = p
            props.addChild(planter)
        }

        // The cooler: its body under the top of the lid's slope (where the road is high enough to clear it), blue
        // with a white top and handles.
        let lidTop = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: P.gap.from)
        let coolerStart = 0.546
        let coolerFrom = kit.roadPoint(at: coolerStart, lateral: 0), coolerTo = kit.roadPoint(at: P.gap.from, lateral: 0)
        let coolerMid = (coolerFrom + coolerTo) * 0.5
        let coolerTurn = kit.roadTurn(at: (coolerStart + P.gap.from) / 2)
        let coolerLength = simd_length(SIMD2<Float>(coolerTo.x - coolerFrom.x, coolerTo.z - coolerFrom.z))
        let blue = KitchenMaterial.toyPaint(CookoutKit.coolerBlue), white = KitchenMaterial.toyPaint(KitchenPalette.chalk)
        kit.part(kit.roundBox, blue, size: [coolerLength, lidTop - 8, 190],
                 at: [coolerMid.x, (lidTop - 8) / 2, coolerMid.z], in: props, turn: coolerTurn)
        kit.part(kit.roundBox, white, size: [coolerLength + 4, 8, 194], at: [coolerMid.x, lidTop - 8, coolerMid.z],
                 in: props, turn: coolerTurn)
        for s in [-1.0, 1.0] as [Float] {
            let grip = coolerTurn.act([0, 0, s * 99])
            kit.part(kit.roundBox, white, size: [min(60, coolerLength * 0.7), 10, 12],
                     at: [coolerMid.x + grip.x, lidTop * 0.65, coolerMid.z + grip.z], in: props, turn: coolerTurn)
        }

        // The picnic basket: wicker sides along its lid, and its two handles arched over the road.
        let basket = CookoutKit.segments(kit, in: [P.basket])
        let wicker = KitchenMaterial.matteFood(CookoutKit.wicker)
        for s in [-1.0, 1.0] {
            if let mesh = Race3DScene.wallMesh(f.points, f.rights, offset: s * 143, height: Race3DScene.deckTop - 0.6,
                                               heights: f.heights, from: 0, only: { basket.contains($0) }) {
                props.addChild(ModelEntity(mesh: mesh, materials: [wicker]))
            }
        }
        let handleWood = KitchenMaterial.wood(.light)
        for at in [P.basket.from + 0.014, P.basket.to - 0.014] {
            kit.place(CookoutKit.arch(kit, radius: 150, thickness: 14, pieces: 12, material: handleWood), at: at,
                      lateral: 0, up: -6)
        }

        // The kettle grill in the middle of the yard, lid on, not lit yet.
        let grill = CookoutKit.kettleGrill()
        grill.position = Race3DScene.world(Vec2(0, 60), y: CookoutKit.deckY)
        grill.orientation = simd_quatf(angle: 0.6, axis: [0, 1, 0])
        props.addChild(grill)
        KitchenProps.castsShadows(props, false)
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case CookoutCup.Look.ketchup, CookoutCup.Look.mustard:
            let ketchup = trap.hazard.look == CookoutCup.Look.ketchup
            let colour = ketchup ? CookoutKit.ketchup : CookoutKit.mustard
            let rig = SquirtRig(kit, trap: trap, colour: colour, cap: colour,
                                bottleLateral: ketchup ? P.ketchupBottle.lateral : P.mustardBottle.lateral)
            squirts[ObjectIdentifier(rig.root)] = rig
            return rig.root
        case CookoutCup.Look.ants:
            let rig = AntRig(kit, trap: trap)
            antRigs[ObjectIdentifier(rig.root)] = rig
            return rig.root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let key = ObjectIdentifier(object)
        if let rig = squirts[key] {
            rig.pose(phase: phase, through: through, time: time)
            return true
        }
        if let rig = antRigs[key] {
            rig.pose(phase: phase, through: through, time: time)
            return true
        }
        return false
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        guard let glass, let glassHand else { return }
        // How far the knock is along: 0 standing (not set off yet), 0...1 through its warning, 1 once it's over.
        let warn = Double(max(1, CookoutCup.patioPicnic.events[P.lemonade].warn))
        var knock = 0.0
        if let on = events.onStep(P.lemonade) {
            knock = min(1, max(0, 1 - Double(on - events.step) / warn))
        }
        let k = Float(knock)
        let fallen = knock >= 1
        // The hand comes down beside the glass through the first 60%, then sweeps it over toward the road.
        let down = min(1, k / 0.6)
        let sweep = max(0, (k - 0.6) / 0.4)
        let over = fallen ? 1 : sweep * sweep * (3 - 2 * sweep)
        Race3DScene.setEnabled(glassHand, knock > 0 && !fallen)
        if knock > 0 && !fallen {
            let high: Float = 520, low: Float = 30
            let y = high + (low - high) * down * down * (3 - 2 * down)
            // From the far side of the glass (-z in the road's frame), pushing toward the road.
            glassHand.position = glassBase + glassTurn.act([0, y, -45 + over * 30])
            glassHand.orientation = glassTurn * simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        }
        // Tipping over toward the road, then lying on its side.
        let angle = Float.pi / 2 * over
        let radius = 4.2 * CookoutKit.unit
        glass.orientation = glassTurn * simd_quatf(angle: angle, axis: [1, 0, 0])
        glass.position = glassBase + glassTurn.act([0, sin(angle) * radius, (1 - cos(angle)) * radius])
        if let glassDrink { Race3DScene.setEnabled(glassDrink, !fallen) }
        if let spill { Race3DScene.setEnabled(spill, fallen) }
    }
}

// MARK: - Flare-ups and the spatula

/// A flare-up (a hazard's model): through the warning small flames flicker up through the bars, and while it acts
/// tall flames roar up over the road, then die back.
@MainActor
final class FlareRig {
    let root: Entity
    private let flames: [(entity: Entity, base: SIMD3<Float>, size: Float, phase: Float)]

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let orange = KitchenMaterial.unlit(CookoutKit.flameOrange, opacity: 0.9)
        let yellow = KitchenMaterial.unlit(CookoutKit.flameYellow, opacity: 0.85)
        let r = Float(min(trap.hazard.halfLength, trap.hazard.halfWidth))
        var made: [(entity: Entity, base: SIMD3<Float>, size: Float, phase: Float)] = []
        let ring = 7
        for k in 0..<ring {
            let a = Float(k) / Float(ring) * 2 * .pi
            let base = SIMD3<Float>(cos(a) * r * 0.55, 0, sin(a) * r * 0.55)
            let flame: Entity = ModelEntity(mesh: kit.sphere, materials: [k % 2 == 0 ? orange : yellow])
            made.append((flame, base, Float(10 + (k * 7) % 6), Float(k) * 1.7))
        }
        // A big one in the middle.
        let big: Entity = ModelEntity(mesh: kit.sphere, materials: [orange])
        let core: Entity = ModelEntity(mesh: kit.sphere, materials: [yellow])
        made.append((big, .zero, 16, 0.4))
        made.append((core, .zero, 10, 2.1))
        root = Entity()
        flames = made
        for f in flames { root.addChild(f.entity) }
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        // How tall the flames stand (0: out).
        let height: Float
        switch phase {
        case .idle: height = 0
        case .warning: height = 0.12 + 0.18 * t
        case .acting: height = t < 0.8 ? 1 : 1 - (t - 0.8) / 0.2 * 0.85
        }
        for f in flames {
            Race3DScene.setEnabled(f.entity, height > 0)
            guard height > 0 else { continue }
            let flicker = 0.75 + 0.25 * sin(Float(time) * 17 + f.phase)
            let tall = 70 * height * flicker * (f.size / 12)
            f.entity.scale = [f.size, max(2, tall), f.size]
            f.entity.position = f.base + [sin(Float(time) * 9 + f.phase) * 2, tall * 0.8, 0]
        }
    }
}

/// A giant spatula flipping a burger (a hazard's model): the burger sits on the verge to the right of the road;
/// through the warning the spatula comes down and slides under it with a scrape; while it acts the burger flips
/// up into the air and the blade sweeps across the road toward its left, shoving anything in the way.
@MainActor
final class SpatulaRig {
    let root: Entity
    private let spatula: Entity
    private let burger: Entity
    /// The burger's resting place across the road from the hazard's middle, and where the sweep ends (just past
    /// the road's left edge, wherever the hazard sits across the road).
    private let rest: Float
    private let sweepEnd: Float

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let u = CookoutKit.unit
        // Just off the road's right edge.
        let restZ = Float(kit.course.track.halfWidth + 40 - trap.hazard.lateral)
        let made = Entity()
        // The blade (its leading edge toward -z), a bent neck and a wooden handle going up and back out to the right.
        let steel = KitchenMaterial.steelBrushed
        kit.part(kit.roundBox, steel, size: [12 * u, 0.6 * u, 10 * u], at: [0, 0.6 * u, 0], in: made)
        for k in 0..<4 {
            // Slots in the blade.
            kit.part(kit.box, KitchenMaterial.enamel(tint: CookoutKit.grillBlack), size: [0.8 * u, 0.7 * u, 6 * u],
                     at: [Float(k - 2) * 2.4 * u + 1.2 * u, 0.62 * u, 0], in: made)
        }
        let neck = simd_quatf(angle: -0.6, axis: [1, 0, 0])
        kit.part(kit.box, steel, size: [2 * u, 0.6 * u, 12 * u], at: [0, 3.5 * u, 9 * u], in: made, turn: neck)
        let handleTurn = simd_quatf(angle: -0.45, axis: [1, 0, 0])
        kit.part(kit.roundBox, KitchenMaterial.wood(.dark), size: [3.4 * u, 2.4 * u, 28 * u], at: [0, 12 * u, 26 * u],
                 in: made, turn: handleTurn)
        // The hand holding it.
        let hand = CookoutKit.hand(kit)
        hand.scale = [0.8, 0.8, 0.8]
        hand.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0]) * simd_quatf(angle: 0.5, axis: [0, 0, 1])
        hand.position = [0, 13 * u, 34 * u]
        made.addChild(hand)
        root = Entity()
        spatula = made
        burger = CookoutKit.burger(kit, cheese: true)
        rest = restZ
        sweepEnd = Float(-(kit.course.track.halfWidth + 20) - trap.hazard.lateral)
        root.addChild(spatula)
        root.addChild(burger)
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        let u = CookoutKit.unit
        var blade = SIMD3<Float>(0, 300, rest - 60)
        var visible = true
        var flip: Float = 0, lift: Float = 0
        switch phase {
        case .idle:
            visible = false
        case .warning:
            // Down onto the road beside the burger in the first half (where it will sweep), then scraping across
            // and under it.
            let down = min(1, t / 0.5)
            let y = 300 * (1 - down * down * (3 - 2 * down))
            let slide = max(0, (t - 0.5) / 0.5)
            blade = [sin(Float(time) * 30) * (slide > 0 ? 3 : 0), y, rest - 60 + slide * 60]
        case .acting:
            // The flip: the burger goes up and over; the blade sweeps across the road to the left.
            let s = min(1, t / 0.7)
            blade = [0, 4 + sin(s * .pi) * 10, rest + (sweepEnd - rest) * s * s * (3 - 2 * s)]
            flip = 2 * .pi * min(1, t / 0.9)
            lift = sin(min(1, t / 0.9) * .pi) * 140
        }
        Race3DScene.setEnabled(spatula, visible)
        spatula.position = blade
        burger.position = [0, lift + (phase == .warning && t > 0.5 ? 0.6 * u : 0), rest]
        burger.orientation = simd_quatf(angle: flip, axis: [1, 0, 0])
    }
}

// MARK: - 2. Grill's On

/// The gas grill, lit: the grate's bars over glowing coals, the lid open behind, burgers and hot dogs sizzling
/// between the roads, the side shelf with its plate and the hot dog pack, and flare-ups, the spatula and the
/// barbecue sauce for hazards. On lap 2 or 3 a hand turns the heat up and the coals glow brighter.
@MainActor
final class GrillsOnArt: RaceSceneArt {
    private typealias G = CookoutCup.GrillsOn
    private var squirts: [ObjectIdentifier: SquirtRig] = [:]
    private var flares: [ObjectIdentifier: FlareRig] = [:]
    private var spatulas: [ObjectIdentifier: SpatulaRig] = [:]
    /// The brighter glow once the heat's turned up, the knob that turns it and the hand that turns it.
    private var hotGlow: Entity?
    private var heatKnob: Entity?
    private var heatHand: Entity?

    override func build(in kit: RaceSceneKit) {
        let u = CookoutKit.unit
        kit.root.addChild(CookoutKit.yard(kit))
        let props = Entity()
        props.name = "grillsOn"
        kit.root.addChild(props)
        let enamel = KitchenMaterial.enamel(tint: CookoutKit.grillBlack)
        let steel = KitchenMaterial.steelBrushed
        let grate = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: 0)

        // The grill's body and firebox, its top just under the bars.
        let g = G.grillTop
        let x0 = Float(g.minX), x1 = Float(g.maxX), z0 = Float(g.minZ), z1 = Float(g.maxZ)
        let w = x1 - x0, d = z1 - z0, mx = (x0 + x1) / 2, mz = (z0 + z1) / 2
        kit.part(kit.box, enamel, size: [w, grate - 40, d], at: [mx, (grate - 40) / 2, mz], in: props)
        // The firebox walls round the top, and the coals glowing in it.
        // (Their tops just under the road, so the two don't flicker where they meet.)
        for (size, at) in [(SIMD3<Float>(w, 40, 10), SIMD3<Float>(mx, grate - 21, z0 + 5)),
                           (SIMD3<Float>(w, 40, 10), SIMD3<Float>(mx, grate - 21, z1 - 5)),
                           (SIMD3<Float>(10, 40, d), SIMD3<Float>(x0 + 5, grate - 21, mz)),
                           (SIMD3<Float>(10, 40, d), SIMD3<Float>(x1 - 5, grate - 21, mz))] {
            kit.part(kit.box, enamel, size: size, at: at, in: props)
        }
        for k in 0..<3 {
            // Three glowing bands of coals.
            let band = ModelEntity(mesh: .generatePlane(width: w - 20, depth: (d - 20) / 3),
                                   materials: [KitchenMaterial.unlit(CookoutKit.coals)])
            band.position = [mx, grate - 30, z0 + 10 + (d - 20) * (Float(k) + 0.5) / 3]
            props.addChild(band)
        }
        // The bars, front to back.
        let bars = Int(w / 28)
        for k in 0...bars {
            kit.part(kit.box, enamel, size: [7, 5, d - 10], at: [x0 + Float(k) * w / Float(bars), grate - 3, mz],
                     in: props)
        }
        // Control knobs along the front.
        for k in 0..<5 {
            // A knob: a steel dial facing the front, with a pointer bar on its face.
            let knob = Entity()
            kit.part(kit.cylinder, steel, size: [4 * u, 2 * u, 4 * u], at: .zero, in: knob,
                     turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
            kit.part(kit.box, enamel, size: [0.8 * u, 3.4 * u, 0.6 * u], at: [0, 1.4 * u, 1.1 * u], in: knob)
            knob.position = [x0 + w * (Float(k) + 0.5) / 5, grate * 0.55, z1 + 1 * u]
            props.addChild(knob)
            if k == 2 { heatKnob = knob }
        }
        // The hand that turns the heat up (on lap 2 or 3): reaching in from the front, fingers on the middle knob.
        let turner = CookoutKit.hand(kit)
        turner.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
        props.addChild(turner)
        heatHand = turner
        // The brighter glow over the coals once it's up.
        let glow = ModelEntity(mesh: .generatePlane(width: w - 20, depth: d - 20),
                               materials: [KitchenMaterial.unlit(CookoutKit.flameYellow, opacity: 0.45)])
        glow.position = [mx, grate - 26, mz]
        props.addChild(glow)
        hotGlow = glow
        // The lid, open, leaning back behind the grate, with its handle bar.
        let lid = Entity()
        kit.part(kit.roundBox, enamel, size: [w, 70 * u, 6 * u], at: [0, 35 * u, 0], in: lid)
        kit.part(kit.cylinder, steel, size: [2 * u, w * 0.8, 2 * u], at: [0, 66 * u, -6 * u], in: lid,
                 turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        lid.position = [mx, grate - 10, z0 - 20]
        lid.orientation = simd_quatf(angle: -0.22, axis: [1, 0, 0])
        props.addChild(lid)

        // The side shelf and a plate of raw burgers waiting beside the sauce.
        let s = G.shelfTop
        let sx0 = Float(s.minX), sx1 = Float(s.maxX), sz0 = Float(s.minZ), sz1 = Float(s.maxZ)
        let shelfY = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: 0.48) - 0.8
        if let mesh = CookoutKit.flat([[sx0, shelfY, sz0], [sx1, shelfY, sz0], [sx0, shelfY, sz1], [sx1, shelfY, sz1]],
                                      uvScale: 1 / 200) {
            props.addChild(ModelEntity(mesh: mesh, materials: [steel]))
        }
        CookoutKit.panel(kit, from: [sx0, 0, sz1], to: [sx1, 0, sz1], top: shelfY, thickness: 6, material: enamel,
                         in: props)
        CookoutKit.panel(kit, from: [sx0, 0, sz0], to: [sx0, 0, sz1], top: shelfY, thickness: 6, material: enamel,
                         in: props)
        // A smaller plate (it's further off), on the shelf inside the bend, clear of the road and the sauce bottle.
        let plate = KitchenProps.plate(unit: 4)
        plate.position = [-500, shelfY, 365]
        props.addChild(plate)
        for k in 0..<2 {
            let raw = CookoutKit.burger(kit, cheese: false, raw: true)
            raw.scale = [0.75, 0.75, 0.75]
            raw.position = plate.position + [Float(k) * 6 - 3, 0.8 * 4 + Float(k) * 9, Float(k) * 5]
            props.addChild(raw)
        }

        // Burgers and hot dogs sizzling between the roads.
        let grill = [(505.0, -330.0), (520.0, -220.0), (505.0, -110.0), (520.0, 0.0), (505.0, 110.0),
                     (520.0, 220.0), (505.0, 330.0)]
        for (k, spot) in grill.enumerated() {
            let b = CookoutKit.burger(kit, cheese: k % 2 == 0)
            b.position = Race3DScene.world(Vec2(spot.0, spot.1), y: grate)
            b.orientation = simd_quatf(angle: Float(k) * 1.3, axis: [0, 1, 0])
            props.addChild(b)
        }
        for k in 0..<6 {
            let dog = CookoutKit.hotDog(kit)
            dog.position = Race3DScene.world(Vec2(-294 + Double(k) * 105, 365), y: grate)
            dog.orientation = simd_quatf(angle: Float(k % 2) * 0.25 - 0.12, axis: [0, 1, 0])
            props.addChild(dog)
        }

        // The hot dog pack: raw sausages showing through the film along both its sides, below the road's edges.
        for at in [G.front.to + 0.009, G.front.to + 0.018] {
            for side in [-1.0, 1.0] {
                kit.place(CookoutKit.hotDog(kit, raw: true), at: at, lateral: side * 80, up: -14)
            }
        }
        KitchenProps.castsShadows(props, false)
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case CookoutCup.Look.flare:
            let rig = FlareRig(kit, trap: trap)
            flares[ObjectIdentifier(rig.root)] = rig
            return rig.root
        case CookoutCup.Look.spatula:
            let rig = SpatulaRig(kit, trap: trap)
            spatulas[ObjectIdentifier(rig.root)] = rig
            return rig.root
        case CookoutCup.Look.sauce:
            let rig = SquirtRig(kit, trap: trap, colour: CookoutKit.sauce, cap: KitchenPalette.chalk,
                                bottleLateral: G.sauceBottle.lateral)
            squirts[ObjectIdentifier(rig.root)] = rig
            return rig.root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let key = ObjectIdentifier(object)
        if let rig = flares[key] { rig.pose(phase: phase, through: through, time: time); return true }
        if let rig = spatulas[key] { rig.pose(phase: phase, through: through, time: time); return true }
        if let rig = squirts[key] { rig.pose(phase: phase, through: through, time: time); return true }
        return false
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        guard let hotGlow, let heatKnob, let heatHand else { return }
        // How far the heat's come up: 0 not yet, 0...1 through its warning (the hand turns the knob), 1 once it's up.
        let warn = Double(max(1, CookoutCup.grillsOn.events[G.heat].warn))
        var up = 0.0
        if let on = events.onStep(G.heat) { up = min(1, max(0, 1 - Double(on - events.step) / warn)) }
        let k = Float(up)
        let turning = up > 0 && up < 1
        Race3DScene.setEnabled(heatHand, turning)
        if turning {
            // Down to the knob through the first half, then turning it.
            let reach = min(1, k / 0.5)
            let eased = reach * reach * (3 - 2 * reach)
            heatHand.position = heatKnob.position + [0, 4 * CookoutKit.unit, 30 + 400 * (1 - eased)]
        }
        let turn = max(0, (k - 0.5) / 0.5)
        heatKnob.orientation = simd_quatf(angle: -turn * 2.2, axis: [0, 0, 1])
        // The coals flicker brighter while it's turning, then stay bright.
        let flicker = turning ? 0.5 + 0.5 * sin(Float(displayTime) * 12) : 1
        Race3DScene.setEnabled(hotGlow, up >= 1 || (turning && turn > 0 && flicker > 0.4))
    }
}

// MARK: - The sprinkler and the ball

/// Where an oscillating sprinkler's spray lands across the road (the road's lateral) at race step `step`, and
/// whether it's spraying: it sweeps from the lawn beyond the road's far side back across the road toward the
/// sprinkler, right to left, so it crosses each of the three lanes as that lane's hazard acts (and shoves you to
/// the right, out of its way, rather than along with it), then ticks back with the water off.
enum SprinklerSweep {
    /// The sweep's period in race steps (the hazards' period).
    static let period = 150.0
    /// The step in the cycle it's over the middle lane, and how far it moves leftward across the road each step
    /// (the three lanes are 42 apart and act 12 steps apart).
    static let middle = 126.0
    static let speed = 3.5
    /// Where it starts, far out on the lawn on the right (spraying), and where it ends, just past the left lane.
    static let farRight = 300.0
    static let end = -(period - middle) * speed

    static func spray(step: Double) -> (lateral: Double, on: Bool) {
        let s = step - floor(step / period) * period
        let start = middle - farRight / speed
        if s >= start { return ((middle - s) * speed, true) }
        // Ticking back from the left lane to the far right, dry.
        return (end + (farRight - end) * s / start, false)
    }
}

/// One lane of the sprinkler's spray (a hazard's model): the road darkens wet through the warning, and while the
/// hazard acts the water drums down on it in a burst of splashes. (The streams arcing over from the sprinkler are
/// drawn by the scene, since one sweep crosses all three lanes.)
@MainActor
final class SprinklerSplashRig {
    let root: Entity
    private let wet: Entity
    private let drops: [(entity: Entity, base: SIMD3<Float>, phase: Float)]

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let r = Float(min(trap.hazard.halfLength, trap.hazard.halfWidth))
        let made = Entity()
        let patch = ModelEntity(mesh: kit.cylinder,
                                materials: [KitchenMaterial.glazedFood(GardenGamesArt.water.mixed(with: HexColor(0x000000),
                                                                                                    amount: 0.3),
                                                                      opacity: 0.45)])
        patch.scale = [r * 1.1, 0.3, r * 1.1]
        patch.position = [0, 0.6, 0]
        made.addChild(patch)
        let water = KitchenMaterial.unlit(GardenGamesArt.water, opacity: 0.8)
        var list: [(entity: Entity, base: SIMD3<Float>, phase: Float)] = []
        for k in 0..<9 {
            let a = Float(k) * 2.4, d = r * (0.25 + 0.7 * Float((k * 5) % 9) / 9)
            let drop: Entity = ModelEntity(mesh: kit.sphere, materials: [water])
            drop.scale = [3, 5, 3]
            list.append((drop, [cos(a) * d, 0, sin(a) * d], Float(k) * 0.37))
            made.addChild(drop)
        }
        root = made
        wet = patch
        drops = list
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        let wetness: Float
        switch phase {
        case .idle: wetness = 0
        case .warning: wetness = 0.3 + 0.7 * t
        case .acting: wetness = 1
        }
        Race3DScene.setEnabled(wet, wetness > 0)
        if wet.components[OpacityComponent.self]?.opacity != wetness {
            wet.components.set(OpacityComponent(opacity: wetness))
        }
        let splashing = phase == .acting
        for d in drops {
            Race3DScene.setEnabled(d.entity, splashing)
            guard splashing else { continue }
            // Each drop bounces up off the road and falls again, fast.
            let c = (Float(time) * 3.2 + d.phase).truncatingRemainder(dividingBy: 1)
            d.entity.position = d.base + [0, 2 + 26 * c * (1 - c) * 4, 0]
        }
    }
}

/// The kids' beach ball (a hazard's model): through the warning it comes bouncing in high from the right, its
/// shadow sliding onto the road under it; while the hazard acts it lands and rolls right across the road to the
/// left, spinning, and on off the far side.
@MainActor
final class BallRig {
    let root: Entity
    private let ball: Entity
    private let radius: Float = 52
    /// Where it lands (on the right verge) and where it's rolled to by the end (just past the left edge), across
    /// the road from the hazard's middle.
    private let landing: Float
    private let gone: Float

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let made = Entity()
        let r = radius
        kit.part(kit.sphere, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [r, r, r], at: .zero, in: made)
        // Three coloured gores round it (lenses through its poles), and a cap at each pole.
        let gores: [HexColor] = [HexColor(0xE8412F), HexColor(0xF6C42B), HexColor(0x2F7FC9)]
        for (k, colour) in gores.enumerated() {
            kit.part(kit.sphere, KitchenMaterial.toyPaint(colour), size: [r * 1.03, r * 1.03, r * 0.6], at: .zero,
                     in: made, turn: simd_quatf(angle: Float(k) * .pi / 3, axis: [0, 1, 0]))
        }
        for pole in [-1.0, 1.0] as [Float] {
            kit.part(kit.sphere, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [r * 0.3, r * 0.3, r * 0.3],
                     at: [0, pole * r * 0.9, 0], in: made)
        }
        root = Entity()
        ball = made
        root.addChild(ball)
        landing = Float(kit.course.track.halfWidth) + 40 - Float(trap.hazard.lateral)
        gone = -Float(kit.course.track.halfWidth) - radius - 40 - Float(trap.hazard.lateral)
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        let r = radius
        var z: Float = 0, y: Float = r, spin: Float = 0
        switch phase {
        case .idle:
            Race3DScene.setEnabled(ball, false)
            return
        case .warning:
            // In from the far right in two bounces, the second landing on the verge as the warning ends.
            // (Already in the air as it comes into sight, clear of the road behind.)
            z = landing + (1 - t) * 330
            let hop = t < 0.45 ? 0.3 + 0.7 * t / 0.45 : (t - 0.45) / 0.55
            let height: Float = t < 0.45 ? 260 : 150
            y = r + height * 4 * hop * (1 - hop) + (t < 0.45 ? 60 * (1 - t / 0.45) : 0)
            spin = (landing - z) / r
        case .acting:
            // Rolling across to the left and away.
            z = landing + (gone - landing) * t
            y = r + 12 * abs(sin(t * .pi * 2))
            spin = (landing - z) / r
        }
        Race3DScene.setEnabled(ball, true)
        ball.position = [0, y, z]
        // Rolling toward -z: it turns about -x.
        ball.orientation = simd_quatf(angle: spin, axis: [-1, 0, 0])
    }
}

// MARK: - 3. Garden Games

/// The back lawn, mown in stripes: the oscillating sprinkler by the start, the raised herb bed you drive up a
/// trowel onto and round, the paddling pool you jump off its end, the croquet hoops, the kids' beach ball, and the
/// hose with its leaky join. On lap 2 or 3 a hand turns the tap on and the mud spreads back up the road.
@MainActor
final class GardenGamesArt: RaceSceneArt {
    private typealias G = CookoutCup.GardenGames
    static let water = HexColor(0x7CC4EE)
    static let soil = HexColor(0x5B3D26)
    static let hose = HexColor(0x3E9B3A)
    private var splashes: [ObjectIdentifier: SprinklerSplashRig] = [:]
    private var balls: [ObjectIdentifier: BallRig] = [:]
    // The sprinkler.
    private var sprinklerBar: Entity?
    private var sprinklerAt = SIMD3<Float>()
    private var streams: [Entity] = []
    // The tap, the hand that turns it, the leak's spray and the spreading mud.
    private var tapHandle: Entity?
    private var tapHand: Entity?
    private var tapAt = SIMD3<Float>()
    private var tapTurn = simd_quatf(angle: 0, axis: [0, 1, 0])
    private var leak: [Entity] = []
    private var leakAt = SIMD3<Float>()
    private var spreadMud: Entity?

    override func build(in kit: RaceSceneKit) {
        let u = CookoutKit.unit
        kit.root.addChild(CookoutKit.yard(kit, decking: false))
        let props = Entity()
        props.name = "gardenGames"
        kit.root.addChild(props)
        let f = kit.frame
        let lawnY: Float = 0.6
        func onLawn(_ at: Double, _ lateral: Double) -> SIMD3<Float> {
            var p = kit.roadPoint(at: at, lateral: lateral)
            p.y = lawnY
            return p
        }

        // The herb bed: dark soil inside the road's U round it, a sleeper side along its open end, and herbs.
        let bedTop = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: 0.3) - 2
        let inner = Float(kit.course.track.halfWidth)
        let southZ = kit.roadPoint(at: 0.24, lateral: 0).z + inner
        let eastX = kit.roadPoint(at: 0.35, lateral: 0).x - inner
        let northZ = kit.roadPoint(at: 0.44, lateral: 0).z - inner
        let westSouth = kit.roadPoint(at: G.trowel.to, lateral: 0).x
        let westNorth = kit.roadPoint(at: G.pool.from, lateral: 0).x + 20
        let soil = KitchenMaterial.matteFood(Self.soil)
        let sleeper = KitchenMaterial.wood(.dark, grain: true, grainRepeats: 2)
        if let mesh = CookoutKit.flat([[westSouth, bedTop, southZ], [eastX, bedTop, southZ],
                                       [westNorth, bedTop, northZ], [eastX, bedTop, northZ]], uvScale: 1 / 200) {
            props.addChild(ModelEntity(mesh: mesh, materials: [soil]))
        }
        // The sleeper along the bed's open end, from the rail by the trowel to the pool.
        let rail = Float(RaceTrackShape.railInner(halfWidth: kit.course.track.halfWidth))
        let sleeperFrom = SIMD3<Float>(westSouth + (westNorth - westSouth) * (rail - inner) / max(1, northZ - southZ),
                                       0, southZ + rail - inner)
        CookoutKit.panel(kit, from: sleeperFrom, to: [westNorth, 0, northZ - 8], top: bedTop + 6,
                         thickness: 16, material: sleeper, in: props)
        // Clear of the rails all round (and the corners' arcs).
        func clear(_ x: Float, _ z: Float, by margin: Float) -> Bool {
            abs(kit.scene.track.lateralOffset(of: Vec2(Double(x), Double(z)))) > Double(rail + margin)
        }
        // Herbs in rows: round basil, spiky chives, dark rosemary, with a label stick at the end of each row.
        var rng = TrackRandom(seed: 0x6A8D_E7)
        let basil = KitchenMaterial.matteFood(HexColor(0x6FBF5E))
        let chive = KitchenMaterial.matteFood(KitchenPalette.leaf.mixed(with: CookoutKit.hedge, amount: 0.4))
        let rosemary = KitchenMaterial.matteFood(HexColor(0x4B6B48))
        let flower = KitchenMaterial.matteFood(HexColor(0xB58AD8))
        var row = 0
        var z = southZ + 70
        while z < northZ - 50 {
            let west = westSouth + (westNorth - westSouth) * (z - southZ) / max(1, northZ - southZ) + 70
            var x = west
            while x < eastX - 50 {
                guard clear(x, z, by: 60) else { x += 95; continue }
                let plant = Entity()
                plant.position = [x + Float(rng.double(-12...12)), bedTop, z + Float(rng.double(-12...12))]
                switch row % 3 {
                case 0:
                    for _ in 0..<6 {
                        let a = Float(rng.unit()) * 2 * .pi, d = Float(rng.double(4...26)), s = Float(rng.double(18...28))
                        kit.part(kit.sphere, basil, size: [s, s * 0.55, s], at: [cos(a) * d, 20 + Float(rng.double(0...40)),
                                                                                 sin(a) * d], in: plant)
                    }
                case 1:
                    for k in 0..<9 {
                        let a = Float(k) * 0.7, d = Float(rng.double(0...16)), h = Float(rng.double(70...110))
                        kit.part(kit.cylinder, chive, size: [2.5, h, 2.5], at: [cos(a) * d, h / 2, sin(a) * d],
                                 in: plant, turn: simd_quatf(angle: Float(rng.double(-0.25...0.25)), axis: [cos(a), 0, sin(a)]))
                        if k % 3 == 0 {
                            kit.part(kit.sphere, flower, size: [7, 7, 7], at: [cos(a) * d, h, sin(a) * d], in: plant)
                        }
                    }
                default:
                    for k in 0..<5 {
                        let a = Float(k) * 1.3, h = Float(rng.double(80...120))
                        let lean = simd_quatf(angle: 0.3, axis: [sin(a), 0, -cos(a)])
                        kit.part(kit.roundBox, rosemary, size: [9, h, 9], at: lean.act([0, h / 2, 0]), in: plant,
                                 turn: lean)
                    }
                }
                props.addChild(plant)
                x += 95
            }
            if clear(west - 40, z, by: 20) {
                kit.part(kit.box, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [22, 34, 2],
                         at: [west - 40, bedTop + 26, z], in: props, turn: simd_quatf(angle: -0.15, axis: [0, 0, 1]))
            }
            row += 1
            z += 85
        }
        // A watering can on the lawn outside the bed's far corner.
        let can = Self.wateringCan(kit)
        can.position = onLawn(0.33, -240)
        can.orientation = kit.roadTurn(at: 0.33) * simd_quatf(angle: 2.2, axis: [0, 1, 0])
        props.addChild(can)

        // The trowel's blade turns up at its open edge; its wooden handle lies back on the lawn to the left.
        let steel = KitchenMaterial.steelBrushed
        let blade = CookoutKit.segments(kit, in: [(from: G.trowel.from - 0.002, to: G.trowel.to)])
        // (Only on the open left: on the right the verge runs on to the bed's rail.)
        for side in [-1.0] {
            if let mesh = Race3DScene.wallMesh(f.points, f.rights, offset: side * 74, height: Race3DScene.deckTop + 7,
                                               heights: f.heights, from: Race3DScene.deckTop - 1,
                                               only: { blade.contains($0) }) {
                props.addChild(ModelEntity(mesh: mesh, materials: [steel]))
            }
        }
        let neck = onLawn(G.trowel.from, -70), grip = onLawn(G.trowel.from - 0.03, -190)
        let handleLength = simd_length(grip - neck)
        kit.part(kit.cylinder, KitchenMaterial.wood(.light), size: [11, handleLength, 11],
                 at: (neck + grip) * 0.5 + [0, 11, 0], in: props,
                 turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(grip - neck)))
        kit.part(kit.cylinder, steel, size: [13, 30, 13], at: neck + simd_normalize(grip - neck) * 15 + [0, 11, 0],
                 in: props, turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(grip - neck)))

        // The paddling pool under the jump: blue water and a striped inflatable ring round it, its middle under the
        // road (the road jumps straight over).
        let poolMid = (kit.roadPoint(at: G.pool.from, lateral: 0) + kit.roadPoint(at: G.pool.to, lateral: 0)) * 0.5
        let poolTurn = kit.roadTurn(at: (G.pool.from + G.pool.to) / 2)
        let half = SIMD2<Float>(48, 125)
        let pool = ModelEntity(mesh: kit.cylinder, materials: [KitchenMaterial.glazedFood(Self.water, opacity: 0.9)])
        pool.scale = [half.x, 0.4, half.y]
        pool.position = [poolMid.x, 1.6, poolMid.z]
        pool.orientation = poolTurn
        props.addChild(pool)
        let ringBlue = KitchenMaterial.toyPaint(HexColor(0x3C8FD8)), ringWhite = KitchenMaterial.toyPaint(KitchenPalette.chalk)
        let pieces = 28
        for k in 0..<pieces {
            let a = Float(k) / Float(pieces) * 2 * .pi
            let local = SIMD3<Float>(cos(a) * (half.x + 14), 16, sin(a) * (half.y + 14))
            // Not where the road crosses over (on the landing side, its verges run out to the rails).
            if abs(local.z) < (local.x > 0 ? rail + 18 : inner + 18) { continue }
            // Nor into the bed's sleeper, on the take-off side to the right.
            if local.x < 0 && local.z > 0 { continue }
            kit.part(kit.sphere, k % 2 == 0 ? ringBlue : ringWhite, size: [18, 17, 18],
                     at: [poolMid.x, 0, poolMid.z] + poolTurn.act(local), in: props)
        }
        // A rubber duck floating in it, beside the road.
        let duck = Self.duck(kit)
        duck.position = [poolMid.x, 1.6, poolMid.z] + poolTurn.act([6, 0, -(inner + 40)])
        duck.orientation = poolTurn * simd_quatf(angle: 0.8, axis: [0, 1, 0])
        props.addChild(duck)

        // Croquet: two hoops over the road, the winning post, balls and a mallet on the lawn.
        let hoopWhite = KitchenMaterial.toyPaint(KitchenPalette.chalk)
        for at in [0.505, 0.56] {
            kit.place(CookoutKit.arch(kit, radius: 152, thickness: 7, pieces: 16, material: hoopWhite), at: at,
                      lateral: 0, up: -4)
        }
        let post = Entity()
        let stripes: [HexColor] = [HexColor(0x2F7FC9), HexColor(0xE8412F), HexColor(0x26231F), HexColor(0xF6C42B)]
        for (k, colour) in stripes.enumerated() {
            kit.part(kit.cylinder, KitchenMaterial.toyPaint(colour), size: [12, 40, 12], at: [0, 20 + Float(k) * 40, 0],
                     in: post)
        }
        kit.part(kit.sphere, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [13, 13, 13], at: [0, 162, 0],
                 in: post)
        post.position = onLawn(0.6, 200)
        props.addChild(post)
        for (k, spot) in [(0.50, 200.0), (0.508, 230.0), (0.585, -205.0)].enumerated() {
            let ball = ModelEntity(mesh: kit.sphere, materials: [KitchenMaterial.toyPaint(stripes[k])])
            ball.scale = [27, 27, 27]
            ball.position = onLawn(spot.0, spot.1) + [0, 27, 0]
            props.addChild(ball)
        }
        let mallet = Entity()
        kit.part(kit.cylinder, KitchenMaterial.wood(.dark), size: [16, 140, 16], at: [0, 16, 0], in: mallet,
                 turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        kit.part(kit.cylinder, KitchenMaterial.wood(.light), size: [5, 540, 5], at: [0, 6, -270], in: mallet,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        mallet.position = onLawn(0.53, -230)
        mallet.orientation = kit.roadTurn(at: 0.53) * simd_quatf(angle: 0.3, axis: [0, 1, 0])
        props.addChild(mallet)

        // The sprinkler on the lawn left of the road by the start: a green sled with a bar of nozzles along the
        // road that rocks as it sweeps, and the streams arcing from it over the road.
        let sled = Entity()
        let green = KitchenMaterial.toyPaint(HexColor(0x2E8B3D)), yellow = KitchenMaterial.toyPaint(HexColor(0xF2C230))
        kit.part(kit.roundBox, green, size: [190, 16, 50], at: [0, 8, 0], in: sled)
        for end in [-1.0, 1.0] as [Float] {
            kit.part(kit.roundBox, green, size: [16, 46, 30], at: [end * 88, 30, 0], in: sled)
        }
        let bar = Entity()
        kit.part(kit.cylinder, yellow, size: [7, 170, 7], at: .zero, in: bar,
                 turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        for k in 0..<9 {
            kit.part(kit.cylinder, yellow, size: [2.5, 9, 2.5], at: [Float(k - 4) * 19, 8, 0], in: bar)
        }
        bar.position = [0, 44, 0]
        sled.addChild(bar)
        sprinklerAt = onLawn(G.sprinkler, -175)
        sled.position = sprinklerAt
        sled.orientation = kit.roadTurn(at: G.sprinkler)
        props.addChild(sled)
        sprinklerBar = bar
        let waterDrop = KitchenMaterial.unlit(Self.water, opacity: 0.75)
        for _ in 0..<(5 * 8) {
            let drop = ModelEntity(mesh: kit.sphere, materials: [waterDrop])
            drop.scale = [3.5, 3.5, 3.5]
            props.addChild(drop)
            streams.append(drop)
        }

        // The tap on its post to the right of the bend before the puddle, and the hose from it along the verge,
        // across the road at its leaky join and off across the lawn.
        let tapPost = Entity()
        kit.part(kit.box, KitchenMaterial.wood(.dark, grain: true), size: [36, 230, 36], at: [0, 115, 0], in: tapPost)
        let brass = KitchenMaterial.enamel(tint: HexColor(0xC8A040))
        kit.part(kit.cylinder, brass, size: [7, 40, 7], at: [0, 170, 30], in: tapPost,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        kit.part(kit.cylinder, brass, size: [7, 30, 7], at: [0, 158, 48], in: tapPost)
        let handle = Entity()
        kit.part(kit.box, KitchenMaterial.toyPaint(HexColor(0xD23A2A)), size: [36, 6, 8], at: [0, 0, 0], in: handle)
        handle.position = [0, 186, 30]
        tapPost.addChild(handle)
        tapAt = onLawn(G.puddle.from - 0.028, 200)
        tapPost.position = tapAt
        let toward = kit.roadPoint(at: G.puddle.from - 0.028, lateral: 0) - tapAt
        tapPost.orientation = simd_quatf(angle: atan2(toward.x, toward.z), axis: [0, 1, 0])
        tapTurn = tapPost.orientation
        props.addChild(tapPost)
        tapHandle = handle
        let reach = CookoutKit.hand(kit)
        reach.scale = [0.6, 0.6, 0.6]
        props.addChild(reach)
        Race3DScene.setEnabled(reach, false)
        tapHand = reach

        let hoseMaterial = KitchenMaterial.glazedFood(Self.hose)
        let leakFraction = (G.puddle.from + G.puddle.to) / 2
        var path: [SIMD3<Float>] = [tapAt + simd_normalize(SIMD3<Float>(toward.x, 0, toward.z)) * 50 + [0, 5, 0]]
        var g = G.puddle.from - 0.024
        while g < leakFraction - 0.004 {
            path.append(onLawn(g, 180) + [0, 5, 0])
            g += 0.006
        }
        path.append(onLawn(leakFraction, 168) + [0, 5, 0])
        for k in 1..<path.count {
            let a = path[k - 1], b = path[k]
            kit.part(kit.cylinder, hoseMaterial, size: [5, simd_length(b - a) + 4, 5], at: (a + b) * 0.5, in: props,
                     turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(b - a)))
        }
        // Across the road and its verges, pressed flat, with the join in the middle.
        let across = Entity()
        kit.part(kit.box, hoseMaterial, size: [10, 1.2, 2 * 168 + 4], at: [0, 0.6, 0], in: across)
        kit.part(kit.cylinder, brass, size: [7, 16, 7], at: [0, 2, 0], in: across,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        kit.place(across, at: leakFraction, lateral: 0)
        leakAt = kit.roadPoint(at: leakFraction, lateral: 0, up: 3)
        for (k, lateral) in [(0, -168.0), (1, -228.0), (2, -288.0)] {
            let a = onLawn(leakFraction + Double(k) * 0.004, lateral) + [0, 5, 0]
            let b = onLawn(leakFraction + Double(k + 1) * 0.004, lateral - 60) + [0, 5, 0]
            kit.part(kit.cylinder, hoseMaterial, size: [5, simd_length(b - a) + 4, 5], at: (a + b) * 0.5, in: props,
                     turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(b - a)))
        }
        for k in 0..<12 {
            let drop = ModelEntity(mesh: kit.sphere, materials: [waterDrop])
            drop.scale = [3, 3, 3]
            drop.name = "leak\(k)"
            props.addChild(drop)
            leak.append(drop)
        }
        // The mud: a wet, rutted puddle with a drier crust at its rim and clods round it, and the stretch it
        // spreads over once the tap's on (`RaceSpill`).
        let mudColour = HexColor(0x5E3C1E)
        props.addChild(RaceSpill.road(kit, from: G.puddle.from - 0.004, to: G.puddle.to + 0.004, halfWidth: 66,
                                      kind: .mud, colour: mudColour, seed: 41, lift: 0.35))
        let spreadEntity = RaceSpill.road(kit, from: G.spread.from, to: G.spread.to + 0.006, halfWidth: 60, lateral: 5,
                                          kind: .mud, colour: mudColour, seed: 42, lift: 0.3)
        props.addChild(spreadEntity)
        Race3DScene.setEnabled(spreadEntity, false)
        spreadMud = spreadEntity

        // A gnome by the first bend, and pots of flowers about the lawn.
        let gnome = Self.gnome(kit)
        gnome.position = onLawn(0.10, -175)
        gnome.orientation = kit.roadTurn(at: 0.10) * simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
        props.addChild(gnome)
        let pots: [(at: Double, lateral: Double)] = [(0.15, 300), (0.62, -260), (0.85, 260), (0.9, -265),
                                                     (0.95, 260), (0.12, -280)]
        for (k, spot) in pots.enumerated() {
            let pot = CookoutKit.planter(kit, seed: k + 3)
            pot.position = onLawn(spot.at, spot.lateral)
            props.addChild(pot)
            // Flowers standing up out of the herbs.
            let petals = KitchenMaterial.toyPaint([HexColor(0xF46A8A), HexColor(0xFFFFFF), HexColor(0xF6C42B)][k % 3])
            for j in 0..<3 {
                let a = Float(j) * 2.1
                let top = SIMD3<Float>(cos(a) * 30, 25 * u + 90 + Float(j) * 15, sin(a) * 30)
                let stem = SIMD3<Float>(top.x, top.y - 22 * u, top.z)
                kit.part(kit.cylinder, KitchenMaterial.matteFood(KitchenPalette.leaf), size: [2.5, simd_length(stem), 2.5],
                         at: [top.x * 0.5, (top.y + 22 * u) / 2, top.z * 0.5], in: pot,
                         turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(stem)))
                kit.part(kit.sphere, petals, size: [22, 8, 22], at: top, in: pot)
                kit.part(kit.sphere, KitchenMaterial.toyPaint(HexColor(0xF2A33A)), size: [8, 6, 8], at: top + [0, 4, 0],
                         in: pot)
            }
        }
        KitchenProps.castsShadows(props, false)
    }

    // MARK: Props

    /// A green plastic watering can about 40 cm long: a tub, a long spout out to +x with a rose on its end and an
    /// arched handle over the top. Origin on the ground.
    static func wateringCan(_ kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let paint = KitchenMaterial.toyPaint(HexColor(0x3A9E5C))
        let body: [SIMD2<Float>] = [[0, 0], [70, 0], [74, 6], [70, 150], [62, 156], [0, 156]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: body, segments: 28), paint, name: "can"))
        kit.part(kit.cylinder, paint, size: [9, 170, 9], at: [120, 120, 0], in: root,
                 turn: simd_quatf(angle: -1.0, axis: [0, 0, 1]))
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0x2E7C47)), size: [22, 10, 22], at: [192, 168, 0],
                 in: root, turn: simd_quatf(angle: -1.0, axis: [0, 0, 1]))
        let grip = CookoutKit.arch(kit, radius: 60, thickness: 12, pieces: 8, material: paint)
        grip.position = [-10, 150, 0]
        grip.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        root.addChild(grip)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A rubber duck about 10 cm long, facing +x, floating on its origin.
    static func duck(_ kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let yellow = KitchenMaterial.toyPaint(HexColor(0xF8CF2A))
        kit.part(kit.sphere, yellow, size: [34, 22, 26], at: [0, 14, 0], in: root)
        kit.part(kit.sphere, yellow, size: [16, 16, 16], at: [22, 40, 0], in: root)
        kit.part(kit.roundBox, KitchenMaterial.toyPaint(HexColor(0xF07E22)), size: [14, 5, 10], at: [38, 38, 0],
                 in: root)
        for side in [-1.0, 1.0] as [Float] {
            kit.part(kit.sphere, KitchenMaterial.toyPaint(HexColor(0x1E1A18)), size: [2.5, 2.5, 2.5],
                     at: [32, 45, side * 9], in: root)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A garden gnome about 35 cm tall: red hat, white beard, blue coat, facing +x. Origin on the ground.
    static func gnome(_ kit: RaceSceneKit) -> Entity {
        let root = Entity()
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0x2D5DA8)), size: [30, 80, 26], at: [0, 40, 0],
                 in: root)
        kit.part(kit.sphere, KitchenMaterial.toyPaint(KitchenPalette.skin), size: [24, 24, 24], at: [0, 100, 0],
                 in: root)
        kit.part(kit.sphere, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [20, 30, 22], at: [12, 78, 0],
                 in: root)
        kit.part(kit.sphere, KitchenMaterial.toyPaint(HexColor(0xE07A6A)), size: [6, 6, 6], at: [24, 100, 0],
                 in: root)
        let hat: [SIMD2<Float>] = [[0, 0], [27, 0], [16, 40], [3, 86], [0, 90]]
        let made = KitchenProps.model(KitchenMeshes.lathe(profile: hat, segments: 18),
                                      KitchenMaterial.toyPaint(HexColor(0xD23A2A)), name: "hat")
        made.position = [-2, 112, 0]
        made.orientation = simd_quatf(angle: 0.25, axis: [0, 0, 1])
        root.addChild(made)
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case CookoutCup.Look.sprinkler:
            let rig = SprinklerSplashRig(kit, trap: trap)
            splashes[ObjectIdentifier(rig.root)] = rig
            return rig.root
        case CookoutCup.Look.ball:
            let rig = BallRig(kit, trap: trap)
            balls[ObjectIdentifier(rig.root)] = rig
            return rig.root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let key = ObjectIdentifier(object)
        if let rig = splashes[key] { rig.pose(phase: phase, through: through, time: time); return true }
        if let rig = balls[key] { rig.pose(phase: phase, through: through, time: time); return true }
        return false
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        let step = time / Racing.dt
        // The sprinkler: the bar tilts toward where the spray lands, and the streams arc over to it.
        let spray = time > 0 ? SprinklerSweep.spray(step: step) : (lateral: SprinklerSweep.farRight, on: false)
        // (Tilted toward the right, +z, by how far over from the sprinkler at -175 the spray lands.)
        let tilt = Float(atan2(spray.lateral + 175, 220))
        sprinklerBar?.orientation = simd_quatf(angle: tilt, axis: [1, 0, 0])
        let perStream = streams.count / 5
        for (k, drop) in streams.enumerated() {
            Race3DScene.setEnabled(drop, spray.on)
            guard spray.on else { continue }
            let stream = k / perStream, along = Double(stream - 2) * 0.004
            let from = sprinklerAt + kit.roadTurn(at: CookoutCup.GardenGames.sprinkler).act([Float(stream - 2) * 38, 50, 0])
            var to = kit.roadPoint(at: CookoutCup.GardenGames.sprinkler + along, lateral: spray.lateral)
            to.y = max(to.y, 0.6)
            let c = (Float(displayTime) * 1.6 + Float(k % perStream) / Float(perStream)).truncatingRemainder(dividingBy: 1)
            let high = 60 + simd_length(to - from) * 0.35
            drop.position = from + (to - from) * c + [0, high * 4 * c * (1 - c), 0]
        }

        // The tap: through its warning a hand comes down and turns it; once it's on the leak sprays and the mud
        // spreads back up the road.
        guard let tapHandle, let tapHand else { return }
        let warn = Double(max(1, CookoutCup.gardenGames.events[G.tap].warn))
        var turned = 0.0
        if let on = events.onStep(G.tap) { turned = min(1, max(0, 1 - (Double(on) - step) / warn)) }
        let k = Float(turned)
        let turning = turned > 0 && turned < 1
        Race3DScene.setEnabled(tapHand, turning)
        if turning {
            let down = min(1, k / 0.5)
            let eased = down * down * (3 - 2 * down)
            // Fingertips down onto the handle (on the road side of the post), then twisting it.
            tapHand.position = tapAt + tapTurn.act([0, 192 + 400 * (1 - eased), 30])
            tapHand.orientation = tapTurn * simd_quatf(angle: Float(max(0, k - 0.5) * 3), axis: [0, 1, 0])
        }
        tapHandle.orientation = simd_quatf(angle: Float(max(0, (k - 0.5) / 0.5)) * .pi / 2, axis: [0, 1, 0])
        let on = turned >= 1
        if let spreadMud { Race3DScene.setEnabled(spreadMud, on) }
        // A trickle at the join before; a spray once it's on.
        for (j, drop) in leak.enumerated() {
            let shown = on || j < 3
            Race3DScene.setEnabled(drop, shown)
            guard shown else { continue }
            let c = (Float(displayTime) * (on ? 2.2 : 1.1) + Float(j) / Float(leak.count)).truncatingRemainder(dividingBy: 1)
            let a = Float(j) * 2.4
            let spread: Float = on ? 34 : 6, height: Float = on ? 70 : 8
            drop.position = leakAt + [cos(a) * spread * c, height * 4 * c * (1 - c), sin(a) * spread * c]
        }
    }
}

// MARK: - Marshmallows

/// A marshmallow on a long stick (a hazard's model), held by a giant hand from outside the bend: it's toasting
/// over the fire; through the warning it catches light, gets pulled back over the road and lowered, flaming, so
/// it's down at the left edge when the hazard starts acting; then it's swiped across the road toward the fire
/// (to blow it out), and goes back over the fire.
@MainActor
final class MarshmallowRig {
    let root: Entity
    private let stick: Entity
    private let hand: Entity
    private let mallow: ModelEntity
    private let flames: [Entity]
    private let length: Float = 650
    /// How far the fire is across the road (to the right) from the hazard's middle.
    private let fire: Float
    /// The marshmallow's last look, so its material only changes when it does.
    private var charred: Bool?

    init(_ kit: RaceSceneKit, trap: RaceSceneCourse.Trap) {
        let made = Entity()
        // The stick along +z from the hand (its origin) to the tip, the marshmallow on the tip.
        kit.part(kit.cylinder, KitchenMaterial.wood(.raw), size: [3.5, length, 3.5], at: [0, 0, length / 2], in: made,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        let puff = ModelEntity(mesh: kit.roundBox, materials: [KitchenMaterial.matteFood(KitchenPalette.chalk)])
        puff.scale = [26, 26, 30]
        puff.position = [0, 0, length - 12]
        made.addChild(puff)
        var list: [Entity] = []
        let orange = KitchenMaterial.unlit(CookoutKit.flameOrange, opacity: 0.9)
        let yellow = KitchenMaterial.unlit(CookoutKit.flameYellow, opacity: 0.85)
        for k in 0..<4 {
            let flame: Entity = ModelEntity(mesh: kit.sphere, materials: [k % 2 == 0 ? orange : yellow])
            made.addChild(flame)
            list.append(flame)
        }
        let grip = CookoutKit.hand(kit)
        grip.scale = [0.7, 0.7, 0.7]
        // Fingers wrapped round the stick's end, the arm going up and back out of the picture.
        grip.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0]) * simd_quatf(angle: -0.9, axis: [0, 0, 1])
        grip.position = [0, -4, 10]
        made.addChild(grip)
        root = Entity()
        stick = made
        hand = grip
        mallow = puff
        flames = list
        // How far the fire is across the road from here (to the right, inside the bend).
        fire = Float((CookoutCup.Dessert.pit - trap.center).rotated(by: -trap.heading).y)
        root.addChild(stick)
        KitchenProps.castsShadows(root, false)
        pose(phase: .idle, through: 0, time: 0)
    }

    func pose(phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let t = Float(through)
        func ease(_ x: Float) -> Float { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
        // Where the tip is (across the road, height), and how steeply the stick slopes down to it.
        let over = SIMD2<Float>(fire - 50, 170), back = SIMD2<Float>(-90, 170), low = SIMD2<Float>(-80, 22),
            swept = SIMD2<Float>(90, 22)
        var tip = over, slope: Float = -0.25, burning: Float = 0
        switch phase {
        case .idle:
            break
        case .warning:
            // It catches light, is pulled back across the road, then lowered to the road's left edge, flaming.
            burning = min(1, t * 2.5)
            if t < 0.55 {
                let e = ease(t / 0.55)
                tip = over + (back - over) * e
                slope = -0.25 + 0.2 * e
            } else {
                let e = ease((t - 0.55) / 0.45)
                tip = back + (low - back) * e
                slope = -0.05 - 0.3 * e
            }
        case .acting:
            // Swept quickly across the road and held low across it while it can knock you, then lifted back.
            burning = 1
            if t < 0.35 {
                tip = low + (swept - low) * ease(t / 0.35)
                slope = -0.35
            } else if t < 0.9 {
                tip = swept
                slope = -0.35
            } else {
                let e = ease((t - 0.9) / 0.1)
                tip = swept + (over - swept) * e
                slope = -0.35 + 0.1 * e
            }
        }
        // The stick points along +z, sloping down by `slope`; the hand is a stick's length back from the tip.
        let turn = simd_quatf(angle: -slope, axis: [1, 0, 0])
        let direction = turn.act([0, 0, 1])
        stick.orientation = turn
        stick.position = SIMD3<Float>(0, tip.y, tip.x) - direction * length
        // Toasting brown over the fire, black and flaming once it's caught.
        let isCharred = burning > 0.5
        if charred != isCharred {
            charred = isCharred
            let toasted = KitchenPalette.chalk.mixed(with: HexColor(0xC8873E), amount: 0.6)
            mallow.model?.materials = [KitchenMaterial.matteFood(isCharred ? HexColor(0x3A2618) : toasted)]
        }
        for (k, flame) in flames.enumerated() {
            Race3DScene.setEnabled(flame, burning > 0)
            guard burning > 0 else { continue }
            let flicker = 0.7 + 0.3 * sin(Float(time) * 19 + Float(k) * 1.9)
            let size = (k < 2 ? 16 : 10) * burning * flicker
            flame.scale = [size, size * 1.8, size]
            flame.position = [Float(k - 2) * 5, 18 + size * 1.2, length - 12 + Float(k % 2) * 6]
        }
    }
}

// MARK: - 4. Dessert

/// Dessert on the patio at sunset: the dessert table laid with cakes and an ice cream cone stand, the watermelon
/// slices and the half watermelon at its end, the log bench, the fire pit lit with marshmallows toasting, the tub
/// of ice cream tipped over on the lawn (its puddle spreading every lap) and a baking tray leant against the table.
/// On lap 2 or 3 a scoop slides off a cone and lands on the table.
@MainActor
final class DessertArt: RaceSceneArt {
    private typealias D = CookoutCup.Dessert
    static let melt = HexColor(0xF6C9D6)
    static let rind = HexColor(0x3E8E3A)
    static let flesh = HexColor(0xE8445A)
    private var squirts: [ObjectIdentifier: SquirtRig] = [:]
    private var mallows: [ObjectIdentifier: MarshmallowRig] = [:]
    private var fireFlames: [(entity: Entity, base: SIMD3<Float>, size: Float, phase: Float)] = []
    /// The melted ice cream's puddle, wider each lap.
    private var puddles: [Entity] = []
    // The cone the scoop slides off, the scoop and the slick it leaves.
    private var cone: Entity?
    private var coneBase = SIMD3<Float>()
    private var coneTurn = simd_quatf(angle: 0, axis: [0, 1, 0])
    private var scoop: Entity?
    private var scoopTo = SIMD3<Float>()
    private var slick: Entity?

    override func build(in kit: RaceSceneKit) {
        let u = CookoutKit.unit
        kit.root.addChild(CookoutKit.yard(kit, decking: false, dusk: true))
        let props = Entity()
        props.name = "dessert"
        kit.root.addChild(props)
        let f = kit.frame
        let lawnY: Float = 0.6
        func onLawn(_ at: Double, _ lateral: Double) -> SIMD3<Float> {
            var p = kit.roadPoint(at: at, lateral: lateral)
            p.y = lawnY
            return p
        }
        let rail = RaceTrackShape.railInner(halfWidth: kit.course.track.halfWidth)

        // The table: a wooden top out to the left of the road from the tray round to the watermelon slices, its
        // far side down to the lawn, and its end.
        let top = KitchenMaterial.wood(.light, grain: true, grainRepeats: 2)
        let side = KitchenMaterial.wood(.dark)
        let tableSegments = CookoutKit.segments(kit, in: [(from: D.tray.to, to: D.gap.from)])
        props.addChild(CookoutKit.slab(kit, segments: tableSegments, inner: -rail, outer: -420, top: top, side: side,
                                       uvScale: 1 / 300))
        CookoutKit.panel(kit, from: kit.roadPoint(at: D.gap.from, lateral: 70), to: kit.roadPoint(at: D.gap.from,
                                                                                                  lateral: -420),
                         top: Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: D.gap.from) - 0.3, material: side,
                         in: props)

        // Cakes and bowls laid out on it.
        let spread: [(at: Double, lateral: Double, make: () -> Entity)] = [
            (0.905, -300, { Self.cake(kit) }),
            (0.950, -260, { KitchenProps.plate(unit: u, tint: KitchenPalette.glazes[2]) }),
            (0.985, -320, { KitchenProps.bowl(unit: u, tint: KitchenPalette.glazes[1]) }),
            (0.012, -240, { Self.cupcake(kit, icing: HexColor(0xF4A3B8)) }),
            (0.018, -275, { Self.cupcake(kit, icing: HexColor(0xFFF4E0)) }),
            (0.092, -300, { KitchenProps.plate(unit: u) }),
            (0.103, -250, { Self.cupcake(kit, icing: HexColor(0x8A5A36)) }),
        ]
        for item in spread {
            kit.place(RaceSceneDressing.ground(item.make()), at: item.at, lateral: item.lateral, up: -0.3,
                      turn: Float(item.at * 41).truncatingRemainder(dividingBy: 6.28))
        }
        // Strawberries in the blue bowl, watermelon slices on the plate at the far end.
        let bowlCentre = kit.roadPoint(at: 0.985, lateral: -320, up: 3 * u)
        for k in 0..<5 {
            let a = Float(k) / 5 * 2 * .pi
            let berry = KitchenProps.cherryTomato(unit: u)
            berry.position = bowlCentre + [cos(a) * 3 * u, 0, sin(a) * 3 * u]
            props.addChild(berry)
        }
        for k in 0..<3 {
            kit.place(Self.watermelonSlice(kit, size: 0.5), at: 0.092, lateral: -300 + Double(k - 1) * 40,
                      up: 1 * u + Float(k) * 2, turn: Float(k) * 0.5)
        }

        // The ice cream cone stand by the stretch the scoop falls on, one cone leaning out over the road.
        let stand = Entity()
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xF2E6D8)), size: [70, 8, 70], at: [0, 4, 0],
                 in: stand)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xF2E6D8)), size: [6, 120, 6], at: [0, 60, 0],
                 in: stand)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xF4A3B8)), size: [80, 6, 80], at: [0, 120, 0],
                 in: stand)
        for k in 0..<3 {
            let a = Float(k) / 3 * 2 * .pi + 0.8
            let other = Self.cone(kit, scoop: [HexColor(0xFFF4E0), HexColor(0x8A5A36), HexColor(0xB7E0B0)][k])
            other.position = [cos(a) * 50, 108, sin(a) * 50]
            stand.addChild(other)
        }
        let standAt = (D.scoop.from + D.scoop.to) / 2
        kit.place(stand, at: standAt, lateral: -215, up: -0.3)
        let leaning = Self.cone(kit, scoop: nil)
        coneBase = kit.roadPoint(at: standAt, lateral: -165, up: 124)
        coneTurn = kit.roadTurn(at: standAt)
        leaning.position = coneBase
        leaning.orientation = coneTurn * simd_quatf(angle: 0.35, axis: [1, 0, 0])
        props.addChild(leaning)
        cone = leaning
        let falling = ModelEntity(mesh: kit.sphere, materials: [KitchenMaterial.glazedFood(Self.melt)])
        falling.scale = [20, 18, 20]
        props.addChild(falling)
        scoop = falling
        scoopTo = kit.roadPoint(at: standAt, lateral: -20, up: 6)
        // Where the scoop lands: a melting splat with drips, soft lumps and sprinkles (`RaceSpill`).
        let splat = RaceSpill.road(kit, from: D.scoop.from, to: D.scoop.to, halfWidth: 62, lateral: -8, kind: .iceCream,
                                   colour: Self.melt, seed: 53, lift: 0.4,
                                   reach: kit.course.track.halfWidth - 1)
        props.addChild(splat)
        Race3DScene.setEnabled(splat, false)
        slick = splat

        // The half watermelon under the jump, cut face up.
        let gapMid = (D.gap.from + D.gap.to) / 2
        var melonAt = kit.roadPoint(at: gapMid, lateral: 0)
        // Sunk a little, so its cut face stays under the log's end.
        melonAt.y = lawnY - 24
        let melon = Entity()
        let r: Float = 70
        let shell: [SIMD2<Float>] = (0...8).map { k in
            let a = Float(8 - k) / 8 * .pi / 2
            return SIMD2<Float>(cos(a) * r, (1 - sin(a)) * r)
        }
        melon.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: [[0, 0]] + shell, segments: 32),
                                          KitchenMaterial.glazedFood(Self.rind), name: "rind"))
        let face = ModelEntity(mesh: .generateCylinder(height: 1, radius: r * 0.92),
                               materials: [KitchenMaterial.glazedFood(Self.flesh)])
        face.position = [0, r + 0.4, 0]
        melon.addChild(face)
        let seed = KitchenMaterial.glazedFood(HexColor(0x1E1A18))
        for k in 0..<10 {
            let a = Float(k) * 2.4, d = r * (0.3 + 0.05 * Float(k % 6))
            kit.part(kit.sphere, seed, size: [3, 1.2, 5], at: [cos(a) * d, r + 1, sin(a) * d], in: melon,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        melon.position = melonAt
        props.addChild(melon)
        // Watermelon slices by the ramps: one at the end of the tabletop, one standing on the lawn below.
        kit.place(Self.watermelonSlice(kit, size: 1.6), at: D.gap.from - 0.011, lateral: -170, up: -0.3, turn: 0)
        let tallSlice = Self.watermelonSlice(kit, size: 2.2)
        tallSlice.position = onLawn(D.ramp, 100)
        tallSlice.orientation = kit.roadTurn(at: D.ramp) * simd_quatf(angle: .pi, axis: [0, 1, 0])
        props.addChild(tallSlice)

        // The log bench: bark under the road, its pale sawn end, and the stump it rests on.
        let bark = KitchenMaterial.matteFood(HexColor(0x5C4030))
        let logFrom = kit.roadPoint(at: D.log.from, lateral: 0), logTo = kit.roadPoint(at: D.log.to, lateral: 0)
        let logMid = (logFrom + logTo) * 0.5
        let logTop = Race3DScene.deckTop + CookoutKit.roadHeight(kit, at: D.log.from) - 1
        let logR = logTop / 2
        let logLength = simd_length(SIMD2<Float>(logTo.x - logFrom.x, logTo.z - logFrom.z))
        let logTurn = kit.roadTurn(at: (D.log.from + D.log.to) / 2)
        // (Round in section: wider than the road, so flattened.)
        kit.part(kit.cylinder, bark, size: [logR, logLength, 105], at: [logMid.x, logR, logMid.z], in: props,
                 turn: logTurn * simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        let end = ModelEntity(mesh: .generateCylinder(height: 2, radius: 1), materials: [KitchenMaterial.wood(.raw)])
        end.scale = [logR, 1, 105]
        end.position = SIMD3<Float>(logTo.x, logR, logTo.z)
        end.orientation = logTurn * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        props.addChild(end)

        // The fire pit: a ring of stones inside the bend, logs and flames, and a warm glow on the ground.
        let pit = Race3DScene.world(D.pit, y: lawnY)
        let ringR = Float(350 - rail) - 30
        let stone = KitchenMaterial.matteFood(HexColor(0x8C8780))
        let stoneDark = KitchenMaterial.matteFood(HexColor(0x6E6A64))
        let stones = 22
        for k in 0..<stones {
            let a = Float(k) / Float(stones) * 2 * .pi
            kit.part(kit.roundBox, k % 3 == 0 ? stoneDark : stone, size: [52, 40 + Float(k % 4) * 6, 40],
                     at: pit + [cos(a) * ringR, 20, sin(a) * ringR], in: props,
                     turn: simd_quatf(angle: -a, axis: [0, 1, 0]))
        }
        let ash = ModelEntity(mesh: .generateCylinder(height: 1, radius: ringR - 18),
                              materials: [KitchenMaterial.matteFood(HexColor(0x3A3430))])
        ash.position = pit + [0, 1, 0]
        props.addChild(ash)
        let glow = ModelEntity(mesh: .generateCylinder(height: 1, radius: ringR * 0.6),
                               materials: [KitchenMaterial.unlit(CookoutKit.coals, opacity: 0.8)])
        glow.position = pit + [0, 2, 0]
        props.addChild(glow)
        for k in 0..<4 {
            let a = Float(k) / 4 * .pi
            kit.part(kit.cylinder, bark, size: [10, 130, 10], at: pit + [0, 14 + Float(k) * 3, 0], in: props,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2 - 0.25, axis: [0, 0, 1]))
        }
        let orange = KitchenMaterial.unlit(CookoutKit.flameOrange, opacity: 0.9)
        let yellow = KitchenMaterial.unlit(CookoutKit.flameYellow, opacity: 0.85)
        for k in 0..<9 {
            let a = Float(k) / 9 * 2 * .pi
            let flame: Entity = ModelEntity(mesh: kit.sphere, materials: [k % 2 == 0 ? orange : yellow])
            props.addChild(flame)
            let d: Float = k == 0 ? 0 : 26
            fireFlames.append((flame, pit + [cos(a) * d, 0, sin(a) * d], k == 0 ? 30 : 18, Float(k) * 1.3))
        }
        // Logs to sit on round the outside of the bend.
        for at in [0.24, 0.33] {
            let seat = Entity()
            kit.part(kit.cylinder, bark, size: [40, 300, 40], at: [0, 40, 0], in: seat,
                     turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
            seat.position = onLawn(at, -(rail + 120))
            seat.orientation = kit.roadTurn(at: at)
            props.addChild(seat)
        }

        // The tub of ice cream tipped over on the lawn at the start of the S, and its puddle across the road.
        let tub = Entity()
        let tubProfile: [SIMD2<Float>] = [[0, 0], [62, 0], [72, 110], [0, 110]]
        tub.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: tubProfile, segments: 28),
                                        KitchenMaterial.toyPaint(HexColor(0xFFF4E0)), name: "tub"))
        let label: [SIMD2<Float>] = [[66, 30], [68.5, 30], [70.5, 80], [68, 80]]
        tub.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: label, segments: 28),
                                        KitchenMaterial.toyPaint(HexColor(0xE8445A)), name: "label"))
        kit.part(kit.sphere, KitchenMaterial.glazedFood(Self.melt), size: [64, 30, 64], at: [0, 108, 0], in: tub)
        tub.position = onLawn(D.melt.from - 0.004, -(rail + 125)) + [0, 61, 0]
        tub.orientation = kit.roadTurn(at: D.melt.from) * simd_quatf(angle: .pi / 2 - 0.1, axis: [1, 0, 0])
        props.addChild(tub)
        // The melt, spreading lap by lap: three ever wider spills of melting ice cream, each with its own wandering
        // edge, drips, lumps and sprinkles (`RaceSpill`), the last out across both verges nearly to the rails (its drips stay inside them).
        let hw = kit.course.track.halfWidth
        for (k, width) in [(0, hw * 0.8), (1, hw + 22), (2, rail - 24)] {
            let puddle = RaceSpill.road(kit, from: D.melt.from, to: D.melt.to, halfWidth: width,
                                        lateral: Double(k - 1) * 5, kind: .iceCream, colour: Self.melt, seed: 60 + k,
                                        lift: 0.3 + Float(k) * 0.12)
            props.addChild(puddle)
            Race3DScene.setEnabled(puddle, k == 0)
            puddles.append(puddle)
        }
        for k in 0..<4 {
            let at = D.melt.from + (D.melt.to - D.melt.from) * (Double(k) + 0.5) / 4
            kit.part(kit.sphere, KitchenMaterial.glazedFood([HexColor(0x8A5A36), HexColor(0xFFF4E0)][k % 2]),
                     size: [30, 10, 24], at: onLawn(at, Double(k % 2 == 0 ? -1 : 1) * (rail + 30)) + [0, 4, 0],
                     in: props)
        }

        // The baking tray leant against the table: its rolled rims along the climb.
        let tray = CookoutKit.segments(kit, in: [D.tray])
        for s in [-1.0, 1.0] {
            if let mesh = Race3DScene.wallMesh(f.points, f.rights, offset: s * (rail + 3), height: 13,
                                               heights: f.heights, only: { tray.contains($0) }) {
                props.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.steelBrushed]))
            }
        }
        KitchenProps.castsShadows(props, false)
    }

    // MARK: Props

    /// A round layer cake about 22 cm across: sponge, cream between the layers, pink icing and cherries on top.
    static func cake(_ kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let sponge = KitchenMaterial.matteFood(HexColor(0xE9C38A))
        let cream = KitchenMaterial.matteFood(HexColor(0xFFF4E0))
        kit.part(kit.cylinder, KitchenMaterial.ceramic(), size: [80, 4, 80], at: [0, 2, 0], in: root)
        kit.part(kit.cylinder, sponge, size: [66, 30, 66], at: [0, 19, 0], in: root)
        kit.part(kit.cylinder, cream, size: [66.5, 6, 66.5], at: [0, 37, 0], in: root)
        kit.part(kit.cylinder, sponge, size: [66, 30, 66], at: [0, 55, 0], in: root)
        kit.part(kit.cylinder, KitchenMaterial.glazedFood(HexColor(0xF4A3B8)), size: [67, 6, 67], at: [0, 72, 0],
                 in: root)
        for k in 0..<6 {
            let a = Float(k) / 6 * 2 * .pi
            kit.part(kit.sphere, KitchenMaterial.glazedFood(HexColor(0xC8261B)), size: [7, 7, 7],
                     at: [cos(a) * 46, 80, sin(a) * 46], in: root)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A cupcake about 7 cm tall: a paper case and a swirl of `icing`.
    static func cupcake(_ kit: RaceSceneKit, icing: HexColor) -> Entity {
        let root = Entity()
        let case_: [SIMD2<Float>] = [[0, 0], [17, 0], [22, 22], [0, 22]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: case_, segments: 18),
                                         KitchenMaterial.toyPaint(HexColor(0x7FB2E8)), name: "case"))
        let swirl: [SIMD2<Float>] = [[0, 22], [23, 22], [21, 30], [14, 36], [9, 42], [3, 47], [0, 48]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: swirl, segments: 18),
                                         KitchenMaterial.glazedFood(icing), name: "icing"))
        return root
    }

    /// An ice cream cone about 12 cm tall (pointing down, its origin at its tip), with a scoop of `scoop` if given.
    static func cone(_ kit: RaceSceneKit, scoop: HexColor?) -> Entity {
        let root = Entity()
        let wafer: [SIMD2<Float>] = [[0, 0], [16, 60], [18, 64], [0, 64]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: wafer, segments: 16),
                                         KitchenMaterial.matteFood(HexColor(0xD9A55B)), name: "wafer"))
        if let scoop {
            kit.part(kit.sphere, KitchenMaterial.glazedFood(scoop), size: [20, 18, 20], at: [0, 72, 0], in: root)
        }
        return root
    }

    /// A slice of watermelon standing on its rind (`size` 1 is about 12 cm long), its point up.
    static func watermelonSlice(_ kit: RaceSceneKit, size: Float) -> Entity {
        let root = Entity()
        let s = size * 6
        kit.part(kit.box, KitchenMaterial.glazedFood(rind), size: [12 * s, 1.2 * s, 2.6 * s], at: [0, 0.6 * s, 0],
                 in: root)
        // The red flesh as a wedge of three steps up to the point.
        for k in 0..<3 {
            let w = 11 * s * (1 - Float(k) * 0.3)
            kit.part(kit.box, KitchenMaterial.glazedFood(flesh), size: [w, 1.9 * s, 2.4 * s],
                     at: [0, (1.2 + 1.9 * (Float(k) + 0.5)) * s, 0], in: root)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case CookoutCup.Look.chocolate:
            let rig = SquirtRig(kit, trap: trap, colour: KitchenPalette.chocolate, cap: KitchenPalette.chalk,
                                bottleLateral: D.chocolateBottle.lateral)
            squirts[ObjectIdentifier(rig.root)] = rig
            return rig.root
        case CookoutCup.Look.marshmallow:
            let rig = MarshmallowRig(kit, trap: trap)
            mallows[ObjectIdentifier(rig.root)] = rig
            return rig.root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let key = ObjectIdentifier(object)
        if let rig = squirts[key] { rig.pose(phase: phase, through: through, time: time); return true }
        if let rig = mallows[key] { rig.pose(phase: phase, through: through, time: time); return true }
        return false
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        // The fire.
        for flame in fireFlames {
            let flicker = 0.7 + 0.3 * sin(Float(displayTime) * 13 + flame.phase)
            let tall = 90 * flicker * (flame.size / 20)
            flame.entity.scale = [flame.size, tall, flame.size]
            flame.entity.position = flame.base + [sin(Float(displayTime) * 7 + flame.phase) * 3, tall * 0.7, 0]
        }
        // The melted ice cream spreads wider every lap.
        for (k, puddle) in puddles.enumerated() { Race3DScene.setEnabled(puddle, events.lap >= k) }

        // The scoop: through the event's warning the cone tips further out and the scoop slides off it, falling
        // onto the road as the warning ends; then the slick is there for the rest of the race.
        guard let cone, let scoop else { return }
        let step = time / Racing.dt
        let warn = Double(max(1, CookoutCup.dessert.events[D.drop].warn))
        var fallen = 0.0
        if let on = events.onStep(D.drop) { fallen = min(1, max(0, 1 - (Double(on) - step) / warn)) }
        let k = Float(fallen)
        let tip = min(1, k / 0.6)
        let wobble: Float = k > 0 && k < 0.6 ? sin(Float(displayTime) * 20) * 0.04 : 0
        // Leaning out toward the road (+z in the road's frame), further and further.
        let lean = 0.35 + 0.5 * tip + wobble
        cone.orientation = coneTurn * simd_quatf(angle: lean, axis: [1, 0, 0])
        // On the cone's top until it's tipped right over, then falling to the road.
        let onCone = coneBase + coneTurn.act([0, 72 * cos(min(lean, 0.85)), 72 * sin(min(lean, 0.85))])
        let drop = max(0, (k - 0.6) / 0.4)
        let bounce: Float = k < 0.6 ? 0 : 60 * sin(drop * .pi) * (1 - drop)
        scoop.position = onCone + (scoopTo - onCone) * drop + SIMD3<Float>(0, bounce, 0)
        scoop.scale = fallen >= 1 ? [30, 8, 30] : [20, 18, 20]
        if let slick { Race3DScene.setEnabled(slick, fallen >= 1) }
    }
}
#endif
