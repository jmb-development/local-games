#if os(iOS)
import SwiftUI
import RealityKit
import AppUI
import RealtimeKit

/// The kitchen round a circuit (docs/LAUNCH_NOTES.md, Racing polish plan): the toy track sits on a tablecloth on
/// a butcher-block worktop inside a real kitchen (backsplash, cabinets, a window, everyday things along the walls),
/// with warm haze between the circuit and the walls instead of a sky and a cloth running to the horizon; big
/// counter-top things stand right beside the road for scale and speed; and the track is made of food, never road:
/// a fondant icing ribbon edged with piped icing on toasted wafer, with a gingham ribbon for the start line
/// (`RaceTrackLook`). Layout comes from `RaceScenery` (pure, tested); this builds it.
///
/// Every piece follows the graphics tier: the room thins its props and drops haze and glass on low phones, the
/// landmarks and scattered props thin with `GraphicsProfile.includesProp(at:)`, and materials fall back to
/// simple ones. All of it is static, casts no shadows and is built once per circuit.
@MainActor
enum RaceKitchen {
    /// How far below the cloth (y = 0) the worktop sits, so the two never flicker.
    static let worktopDrop: Float = 1.2

    // MARK: Room, haze and backdrop

    /// The room round `plan`, positioned in the world (worktop just under the cloth).
    static func room(_ plan: RaceScenery.RoomPlan, seed: Int) -> Entity {
        let half = SIMD2<Float>(Float(plan.roomHalf.x), Float(plan.roomHalf.y))
        // `.all`: the chase camera turns all the way round, so every side needs a wall.
        let room = KitchenRoom.build(around: half, unit: RaceScenery.roomUnit, enclosure: .all, counter: .butcherBlock,
                                     wallGap: Float(plan.wallGap), cabinetTint: KitchenPalette.cabinet, window: true,
                                     props: true, haze: false, seed: seed)
        room.position = [Float(plan.centre.x), -worktopDrop, Float(plan.centre.y)]
        return room
    }

    /// The warm haze ring between the circuit and the walls (empty on low phones).
    static func haze(_ plan: RaceScenery.RoomPlan) -> Entity {
        let curtain = KitchenAtmosphere.hazeCurtain(radius: Float(plan.hazeRadius), height: Float(plan.wallHeight * 0.75),
                                                    strength: 0.4)
        curtain.position = [Float(plan.centre.x), -worktopDrop + 0.2, Float(plan.centre.y)]
        return curtain
    }

    /// The backdrop above the walls: the kit's warm wall-to-ceiling dome, just big enough to enclose the room.
    static func dome(_ plan: RaceScenery.RoomPlan) -> Entity {
        let dome = KitchenProps.skyDome(radius: Float(plan.domeRadius))
        dome.position = [Float(plan.centre.x), 0, Float(plan.centre.y)]
        return dome
    }

    // MARK: Landmarks

    /// The big counter-top things beside the road (`RaceScenery.landmarks`), each on a soft contact shadow, its
    /// front toward the road. Thinned on lower tiers.
    static func landmarks(_ spots: [RaceScenery.Landmark]) -> Entity {
        let root = Entity()
        root.name = "landmarks"
        let profile = GraphicsSettings.profile
        let u = RaceScenery.landmarkUnit
        for (i, spot) in spots.enumerated() where profile.includesProp(at: i) {
            let holder = Entity()
            holder.addChild(KitchenProps.contactShadow(radius: Float(RaceScenery.landmarkRadius) * 1.3))
            holder.addChild(landmark(spot.pick, unit: u))
            // On the cloth: `RaceScenery` keeps landmarks clear of hills.
            holder.position = [Float(spot.position.x), 0, Float(spot.position.y)]
            holder.orientation = simd_quatf(angle: Float(spot.facing), axis: [0, 1, 0])
            KitchenProps.castsShadows(holder, false)
            root.addChild(holder)
        }
        return root
    }

    /// Where the steam leaves each kettle that `landmarks(_:)` builds on this tier (world space): the tip of the
    /// kit kettle's spout, 13.8 cm out along its +X and 13.4 cm up, at the landmarks' unit.
    static func kettleSpouts(_ spots: [RaceScenery.Landmark]) -> [SIMD3<Float>] {
        let profile = GraphicsSettings.profile
        let u = RaceScenery.landmarkUnit
        let tip = SIMD3<Float>(13.8, 13.4, 0) * u
        return spots.enumerated().compactMap { i, spot in
            guard spot.pick == 1, profile.includesProp(at: i) else { return nil }
            let turn = simd_quatf(angle: Float(spot.facing), axis: [0, 1, 0])
            return SIMD3<Float>(Float(spot.position.x), 0, Float(spot.position.y)) + turn.act(tip)
        }
    }

    /// One landmark. Set dressing wears at most one muted glaze, never a player colour at full strength.
    private static func landmark(_ pick: Int, unit u: Float) -> Entity {
        let glaze = { (i: Int) in KitchenPalette.glazes[i % KitchenPalette.glazes.count].mixed(with: KitchenPalette.ceramic, amount: 0.25) }
        switch pick {
        case 0: return KitchenProps.cerealBox(unit: u, tint: glaze(0))
        case 1: return KitchenProps.kettle(unit: u, tint: glaze(1))
        case 2: return KitchenProps.mugStack(unit: u, count: 3)
        case 3: return KitchenProps.toaster(unit: u)
        case 4: return KitchenProps.canister(unit: u, tint: glaze(3))
        case 5: return KitchenProps.plateStack(unit: u, count: 5)
        default: return KitchenProps.utensilCrock(unit: u)
        }
    }

    // MARK: Toy track

    /// The minimap's road colour: the theme's road softened toward cream (warm grey on a grey theme).
    static func plastic(_ theme: RaceTheme) -> HexColor {
        RaceLook.safe(theme.road).mixed(with: KitchenPalette.ceramic, amount: 0.45)
    }

    private static var materials: [String: any RealityKit.Material] = [:]

    /// The driving surface: rolled fondant in the circuit's pastel (`RaceTrackLook.fondant`), with rolling-pin
    /// ridges across it, a sparkle of sugar and a row of piped icing beads along both edges. Satin, not glossy.
    /// Expects `ribbon` UVs (u along the road in pieces, v across it). Cached per colour and tier.
    static func trackMaterial(_ theme: RaceTheme) -> any RealityKit.Material {
        let base = RaceTrackLook.fondant(theme)
        let quality = KitchenMaterial.quality
        let key = "fondant-\(base.rgb)-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let material: any RealityKit.Material
        if quality != .simple, let texture = RaceSceneSurfaces.fondant(base) ?? fondantTexture(base) {
            // Rolled fondant (`RaceSceneSurfaces.fondant`): one texture spans three track pieces, so its tone
            // patches, dusting and pits don't repeat piece by piece. A satin sheen, so it reads as sugar paste.
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: 0.6)
            m.metallic = .init(floatLiteral: 0)
            m.clearcoat = .init(floatLiteral: 0.3)
            m.clearcoatRoughness = .init(floatLiteral: 0.35)
            m.textureCoordinateTransform = .init(scale: [1 / RaceSceneSurfaces.fondantPieces, 1])
            if quality == .detailed, let normal = KitchenTextures.detailNormal(.plaster) {
                m.normal = .init(texture: KitchenTextures.repeating(normal))
            }
            material = m
        } else {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.75, isMetallic: false)
        }
        materials[key] = material
        return material
    }

    /// One track piece of fondant, drawn once: x runs along the road (a piece is about 110 long), y across it
    /// (the road's 140 width). Beads are drawn as ellipses so they come out round on the road.
    private static func fondantTexture(_ base: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-fondant-\(base.rgb)") { ctx, s in
            let shade = base.mixed(with: KitchenPalette.chocolate, amount: 0.12)
            let shine = base.mixed(with: KitchenPalette.chalk, amount: 0.5)
            ctx.setFillColor(base.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // Rolling-pin ridges across the road: soft light bands with a faint shadow after each (they also
            // give a sense of speed).
            for k in 0..<3 {
                let x0 = s * (0.08 + 0.33 * CGFloat(k))
                for j in 0..<6 {
                    let a = 0.11 * (1 - abs(CGFloat(j) - 2.5) / 3)
                    ctx.setFillColor(shine.uiColor(alpha: a).cgColor)
                    ctx.fill(CGRect(x: x0 + CGFloat(j) * s * 0.012, y: 0, width: s * 0.012, height: s))
                }
                ctx.setFillColor(shade.uiColor(alpha: 0.07).cgColor)
                ctx.fill(CGRect(x: x0 + s * 0.075, y: 0, width: s * 0.02, height: s))
            }
            // A sparkle of sugar (deterministic).
            var seed: UInt32 = 0x2545_F491
            func next() -> CGFloat {
                seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                return CGFloat(seed % 10_000) / 10_000
            }
            for _ in 0..<260 {
                let r = 0.6 + next() * 0.9
                ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.35 + next() * 0.35).cgColor)
                ctx.fillEllipse(in: CGRect(x: next() * s, y: s * 0.1 + next() * s * 0.8, width: r, height: r))
            }
            // The fondant's rolled edge, a touch darker, then a row of piped icing beads just inside it.
            let rim = max(2, s * 0.012)
            ctx.setFillColor(shade.uiColor(alpha: 0.6).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: rim))
            ctx.fill(CGRect(x: 0, y: s - rim, width: s, height: rim))
            let beads = 15
            let w = s / CGFloat(beads) * 0.94, h = w * 110 / 140
            for edge in [0.048, 0.952] as [CGFloat] {
                for i in 0..<beads {
                    let cx = (CGFloat(i) + 0.5) * s / CGFloat(beads), cy = s * edge
                    let bead = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
                    ctx.setFillColor(shade.uiColor(alpha: 0.5).cgColor)
                    ctx.fillEllipse(in: bead.offsetBy(dx: 0.6, dy: -1.2))
                    ctx.setFillColor(RaceTrackLook.icing.uiColor.cgColor)
                    ctx.fillEllipse(in: bead)
                    ctx.setFillColor(UIColor(white: 1, alpha: 0.8).cgColor)
                    ctx.fillEllipse(in: CGRect(x: cx - w * 0.22, y: cy, width: w * 0.24, height: h * 0.26))
                }
            }
        }
    }

    /// Toasted wafer for the kerb lips and the slab's sides: golden with two cream filling layers and grooves, all
    /// running along the road (the sweep's u runs across each face), so a long or short segment never stretches
    /// the pattern. `toasted` bakes every other piece a little darker, so the kerbs read as biscuits laid end to end.
    static func wafer(toasted: Bool) -> any RealityKit.Material {
        let quality = KitchenMaterial.quality
        let tone = toasted ? RaceTrackLook.wafer.mixed(with: KitchenPalette.chocolate, amount: 0.1) : RaceTrackLook.wafer
        let key = "wafer-\(tone.rgb)-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let material: any RealityKit.Material
        if quality != .simple, let texture = waferTexture(tone) {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: 0.85)
            m.metallic = .init(floatLiteral: 0)
            material = m
        } else {
            material = SimpleMaterial(color: tone.uiColor, roughness: 0.85, isMetallic: false)
        }
        materials[key] = material
        return material
    }

    private static func waferTexture(_ tone: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-wafer-\(tone.rgb)") { ctx, s in
            let groove = tone.mixed(with: KitchenPalette.chocolate, amount: 0.35)
            let light = tone.mixed(with: KitchenPalette.butter, amount: 0.3)
            ctx.setFillColor(tone.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            ctx.setFillColor(light.uiColor(alpha: 0.5).cgColor)
            for x in [0.04, 0.46, 0.82] as [CGFloat] { ctx.fill(CGRect(x: s * x, y: 0, width: s * 0.1, height: s)) }
            ctx.setFillColor(KitchenPalette.ceramic.uiColor.cgColor)
            for x in [0.3, 0.64] as [CGFloat] { ctx.fill(CGRect(x: s * x, y: 0, width: s * 0.08, height: s)) }
            ctx.setFillColor(groove.uiColor.cgColor)
            for x in [0.18, 0.56, 0.95] as [CGFloat] { ctx.fill(CGRect(x: s * x, y: 0, width: max(2, s * 0.012), height: s)) }
        }
    }

    /// Re-dresses the toy track's pieces (`RaceTrackPieces.build`, found by their part names) in the kitchen
    /// idea: wafer kerbs and sides, biscuit clips, sugar-glazed rails in the theme's barrier colour and
    /// marshmallow-cream posts. Geometry and collision are untouched.
    static func dress(_ toyTrack: Entity, theme: RaceTheme) {
        let swaps: [String: any RealityKit.Material] = [
            "kerbA": wafer(toasted: false),
            "kerbB": wafer(toasted: true),
            "clip": KitchenMaterial.matteFood(RaceTrackLook.wafer.mixed(with: KitchenPalette.chocolate, amount: 0.35)),
            "rail": KitchenMaterial.glazedFood(RaceLook.softened(theme.barrier, amount: 0.32)),
            "post": KitchenMaterial.matteFood(KitchenPalette.ceramic),
        ]
        for case let model as ModelEntity in toyTrack.children {
            if let material = swaps[model.name] { model.model?.materials = [material] }
        }
    }

    /// A round bead of piped royal icing along the outer top edge of the slab on both sides (over hills and up
    /// the banked lips), so the track's edge and thickness read from far away. Purely visual: it sits outside the
    /// deck, on the wafer's outer rim.
    static func icingEdge(_ f: RaceTrackPieces.Frame) -> Entity {
        let edge = Float(RaceTrackShape.slabEdge(halfWidth: f.halfWidth))
        let radius: Float = 1.5
        // Clockwise round the bead (seen with the road's right to the right), so every face's normal points out.
        let angles: [Float] = [180, 150, 120, 90, 60, 30, 0, -35, -70].map { $0 * .pi / 180 }
        func section(_ top: Float) -> [SIMD2<Float>] {
            let c = SIMD2<Float>(edge - 0.2, top + 0.4)
            return angles.map { c + radius * SIMD2<Float>(cos($0), sin($0)) }
        }
        var batch = RaceBatch()
        batch.add("icing", KitchenMaterial.matteFood(RaceTrackLook.icing)) { g in
            RaceTrackPieces.sweep(&g, f) { i in section(Float(RaceTrackShape.lipTop(berm: f.berms[i], side: 1))) }
            RaceTrackPieces.sweep(&g, f) { i in
                // The mirror image, reversed so it still runs left to right.
                Array(section(Float(RaceTrackShape.lipTop(berm: f.berms[i], side: -1))).map { SIMD2<Float>(-$0.x, $0.y) }.reversed())
            }
        }
        let entity = batch.entity(name: "icingEdge")
        KitchenProps.castsShadows(entity, false)
        return entity
    }

    /// The start line: a gingham ribbon laid across the road (dark checks on cream, the chequered flag in kitchen
    /// cloth), with a darker hem along both sides. `y` is its height.
    static func startRibbon(_ track: Track, y: Float) -> Entity {
        let pose = track.pose(atDistance: 0)
        let f = Vec2(angle: pose.heading), r = f.perpendicular
        let hw = track.halfWidth, half = 9.0, check = 9.0   // one gingham repeat (two checks) is 9 long
        func corner(_ along: Double, _ across: Double) -> SIMD3<Float> {
            Race3DScene.world(pose.position + f * along + r * across, y: y)
        }
        let entity = Entity()
        entity.name = "startRibbon"
        // The cloth.
        let positions = [corner(-half, -hw), corner(half, -hw), corner(-half, hw), corner(half, hw)]
        let uvs = [SIMD2<Float>(0, 0), SIMD2<Float>(Float(2 * half / check), 0), SIMD2<Float>(0, Float(2 * hw / check)),
                   SIMD2<Float>(Float(2 * half / check), Float(2 * hw / check))]
        if let mesh = flat(positions, uvs) {
            entity.addChild(ModelEntity(mesh: mesh, materials: [ribbonMaterial()]))
        }
        // The hems: thin bands a hair above the cloth.
        var hems = RaceBatch()
        hems.add("hem", KitchenMaterial.matteFood(KitchenPalette.rubber.mixed(with: KitchenPalette.chalk, amount: 0.15))) { g in
            for side in [-1.0, 1.0] {
                let a = side * half, b = side * (half - 1.4)
                let up = SIMD3<Float>(0, 1, 0)
                let p = [corner(a, -hw), corner(b, -hw), corner(b, hw), corner(a, hw)].map { $0 + [0, 0.06, 0] }
                g.append(p, [up, up, up, up], [[0, 0], [1, 0], [1, 1], [0, 1]], [0, 1, 2, 0, 2, 3])
            }
        }
        hems.add(to: entity)
        KitchenProps.castsShadows(entity, false)
        return entity
    }

    private static func ribbonMaterial() -> any RealityKit.Material {
        let quality = KitchenMaterial.quality
        let key = "ribbon-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let dark = KitchenPalette.rubber, light = KitchenPalette.chalk
        let material: any RealityKit.Material
        if quality != .simple, let texture = KitchenTextures.gingham(check: dark, base: light, opacity: 1) {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: 0.9)
            m.metallic = .init(floatLiteral: 0)
            m.sheen = .init(tint: UIColor(white: 0.3, alpha: 1))
            material = m
        } else {
            material = SimpleMaterial(color: dark.mixed(with: light, amount: 0.45).uiColor, roughness: 0.9, isMetallic: false)
        }
        materials[key] = material
        return material
    }

    /// An upward-facing mesh from four corners (two triangles: 0 1 2 and 1 3 2, wound to face up) and their UVs.
    private static func flat(_ p: [SIMD3<Float>], _ uv: [SIMD2<Float>]) -> MeshResource? {
        guard p.count == 4, uv.count == 4 else { return nil }
        var indices: [UInt32] = []
        for tri in [[UInt32(0), 1, 2], [1, 3, 2]] {
            let a = p[Int(tri[0])], b = p[Int(tri[1])], c = p[Int(tri[2])]
            indices += cross(b - a, c - a).y >= 0 ? tri : [tri[0], tri[2], tri[1]]
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(p)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// The road surface between lateral offsets `from` and `to` along the closed centreline, with track-piece UVs:
    /// u counts pieces along the road (`along[i]` is point i's centreline distance, `lap` the whole length), v runs
    /// 0 to 1 across. Faces up (+Y); `heights` lifts it over hills.
    static func ribbon(_ points: [Vec2], _ rights: [Vec2], along: [Double], lap: Double, piece: Double,
                       from: Double, to: Double, y: Float, heights: [Float]?) -> MeshResource? {
        let n = points.count
        guard n >= 3, along.count == n, piece > 0 else { return nil }
        var positions: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(n * 4)
        uvs.reserveCapacity(n * 4)
        indices.reserveCapacity(n * 6)
        for i in 0..<n {
            let j = (i + 1) % n
            let base = UInt32(positions.count)
            let yi = y + (heights?[i] ?? 0), yj = y + (heights?[j] ?? 0)
            let ui = Float(along[i] / piece), uj = Float((j == 0 ? lap : along[j]) / piece)
            positions += [Race3DScene.world(points[i] + rights[i] * from, y: yi),
                          Race3DScene.world(points[i] + rights[i] * to, y: yi),
                          Race3DScene.world(points[j] + rights[j] * from, y: yj),
                          Race3DScene.world(points[j] + rights[j] * to, y: yj)]
            uvs += [SIMD2<Float>(ui, 0), SIMD2<Float>(ui, 1), SIMD2<Float>(uj, 0), SIMD2<Float>(uj, 1)]
            // Wind both triangles to face up (+Y).
            for tri in [[base, base + 1, base + 2], [base + 1, base + 3, base + 2]] {
                let pa = positions[Int(tri[0])], pb = positions[Int(tri[1])], pc = positions[Int(tri[2])]
                indices += cross(pb - pa, pc - pa).y >= 0 ? tri : [tri[0], tri[2], tri[1]]
            }
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: positions.count))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }
}
#endif
