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
    static func yard(_ kit: RaceSceneKit) -> Entity {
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
            let colour = skyHorizon.mixed(with: skyZenith, amount: (Double(b) + 0.5) / Double(bands))
            sky.addChild(domeBand(from: from, to: to, colour: colour))
        }
        sky.addChild(domeBand(from: -.pi / 2, to: 0, colour: hedge))
        sky.position = centre
        sky.scale = [rx, height, rz]
        root.addChild(sky)

        // The lawn.
        let grass = ModelEntity(mesh: .generatePlane(width: rx * 2.05, depth: rz * 2.05),
                                materials: [KitchenMaterial.matteFood(lawn)])
        grass.position = centre + [0, 0.3, 0]
        root.addChild(grass)

        // Decking under the circuit, with world-space grain, and a darker rim where it meets the lawn.
        if let bounds = kit.scene.track.bounds {
            let pad: Float = 220
            let x0 = Float(bounds.min.x) - pad, x1 = Float(bounds.max.x) + pad
            let z0 = Float(bounds.min.y) - pad, z1 = Float(bounds.max.y) + pad
            if let mesh = flat([[x0, deckY, z0], [x1, deckY, z0], [x0, deckY, z1], [x1, deckY, z1]],
                               uvScale: 1 / 300) {
                root.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.wood(.light, grain: true,
                                                                                       grainRepeats: 1)]))
            }
            let rim = KitchenMaterial.wood(.dark)
            let w = x1 - x0, d = z1 - z0, mx = (x0 + x1) / 2, mz = (z0 + z1) / 2
            kit.part(kit.box, rim, size: [w + 32, 6, 16], at: [mx, 3, z0 - 8], in: root)
            kit.part(kit.box, rim, size: [w + 32, 6, 16], at: [mx, 3, z1 + 8], in: root)
            kit.part(kit.box, rim, size: [16, 6, d], at: [x0 - 8, 3, mz], in: root)
            kit.part(kit.box, rim, size: [16, 6, d], at: [x1 + 8, 3, mz], in: root)
        }

        // A plank fence just inside the sky, with posts.
        let fence = KitchenMaterial.wood(.dark, grain: true, grainRepeats: 2)
        let post = KitchenMaterial.wood(.dark)
        let panels = 56
        func ring(_ a: Float, _ inset: Float) -> SIMD3<Float> {
            centre + [cos(a) * (rx * 0.97 - inset), 0, sin(a) * (rz * 0.97 - inset)]
        }
        for k in 0..<panels {
            let a = Float(k) / Float(panels) * 2 * .pi, b = Float(k + 1) / Float(panels) * 2 * .pi
            let p = ring(a, 0), q = ring(b, 0)
            let turn = simd_quatf(angle: -atan2(q.z - p.z, q.x - p.x), axis: [0, 1, 0])
            kit.part(kit.box, fence, size: [simd_length(q - p) + 2, 230, 8], at: (p + q) * 0.5 + [0, 115, 0],
                     in: root, turn: turn)
            kit.part(kit.box, post, size: [14, 250, 14], at: p + [0, 125, 0], in: root)
        }
        // Shrubs in front of it.
        let leaf = KitchenMaterial.matteFood(hedge)
        let leafLight = KitchenMaterial.matteFood(hedgeLight)
        var rng = TrackRandom(seed: 0xC0_0C0E)
        let shrubs = 40
        for k in 0..<shrubs {
            let a = (Float(k) + Float(rng.unit()) * 0.6) / Float(shrubs) * 2 * .pi
            let r = Float(rng.double(70...140))
            kit.part(kit.sphere, k % 3 == 0 ? leafLight : leaf, size: [r, r * 0.8, r],
                     at: ring(a, r * 0.8) + [0, r * 0.5, 0], in: root)
        }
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
        let madePuddle = ModelEntity(mesh: .generateCylinder(height: 1, radius: 1), materials: [sauce])
        let size = SIMD3<Float>(Float(trap.hazard.halfLength) * 0.95, 1.2, Float(trap.hazard.halfWidth) * 0.95)
        madePuddle.scale = size
        madePuddle.position = [0, 0.7, 0]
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
            kit.place(item.make(), at: item.at, lateral: item.lateral, up: -0.3,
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
        let spillSegments = CookoutKit.segments(kit, in: [P.spill])
        if let mesh = Race3DScene.strip(f.points, f.rights, from: -66, to: 66, y: Race3DScene.deckTop + 0.5,
                                        heights: f.heights, segments: { spillSegments.contains($0) }) {
            let puddle = ModelEntity(mesh: mesh, materials: [KitchenMaterial.glazedFood(CookoutKit.lemonade,
                                                                                        opacity: 0.75)])
            props.addChild(puddle)
            Race3DScene.setEnabled(puddle, false)
            spill = puddle
        }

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
        let plate = KitchenProps.plate(unit: 4.5)
        plate.position = [-705, shelfY, 340]
        props.addChild(plate)
        for k in 0..<2 {
            let raw = CookoutKit.burger(kit, cheese: false, raw: true)
            raw.scale = [0.75, 0.75, 0.75]
            raw.position = plate.position + [Float(k) * 6 - 3, 0.8 * 4.5 + Float(k) * 9, Float(k) * 5]
            props.addChild(raw)
        }

        // Burgers and hot dogs sizzling between the roads.
        let grill = [(660.0, -300.0), (800.0, -150.0), (660.0, 0.0), (800.0, 150.0), (660.0, 300.0),
                     (800.0, -330.0), (800.0, 330.0)]
        for (k, spot) in grill.enumerated() {
            let b = CookoutKit.burger(kit, cheese: k % 2 == 0)
            b.position = Race3DScene.world(Vec2(spot.0, spot.1), y: grate)
            b.orientation = simd_quatf(angle: Float(k) * 1.3, axis: [0, 1, 0])
            props.addChild(b)
        }
        for k in 0..<6 {
            let dog = CookoutKit.hotDog(kit)
            dog.position = Race3DScene.world(Vec2(-420 + Double(k) * 150, 365), y: grate)
            dog.orientation = simd_quatf(angle: Float(k % 2) * 0.25 - 0.12, axis: [0, 1, 0])
            props.addChild(dog)
        }

        // The hot dog pack: raw sausages showing through the film along both its sides, below the road's edges.
        for at in [G.front.to + 0.005, G.front.to + 0.017] {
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
#endif
