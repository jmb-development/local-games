#if os(iOS)
import SwiftUI
import RealityKit
import AppUI
import RealtimeKit

/// The kitchen round a circuit (docs/LAUNCH_NOTES.md, Racing polish plan): the toy track sits on a tablecloth on
/// a butcher-block worktop inside a real kitchen (backsplash, cabinets, a window, everyday things along the walls),
/// with warm haze between the circuit and the walls instead of a sky and a cloth running to the horizon; big
/// counter-top things stand right beside the road for scale and speed; and the road itself is snap-together toy
/// track instead of asphalt with lane dashes. Layout comes from `RaceScenery` (pure, tested); this builds it.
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

    /// The road colour: the theme's road softened toward cream, so a grey "asphalt" theme becomes warm grey toy
    /// plastic and a coloured road becomes a pastel one.
    static func plastic(_ theme: RaceTheme) -> HexColor {
        RaceLook.safe(theme.road).mixed(with: KitchenPalette.ceramic, amount: 0.45)
    }

    private static var materials: [String: any RealityKit.Material] = [:]

    /// Snap-together plastic track: the piece texture (a moulded lip along each edge, a seam across each end) in
    /// satin plastic. Expects `ribbon` UVs (u along the road in pieces, v across it). Cached per colour and tier.
    static func trackMaterial(_ theme: RaceTheme) -> any RealityKit.Material {
        let base = plastic(theme)
        let quality = KitchenMaterial.quality
        let key = "track-\(base.rgb)-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let material: any RealityKit.Material
        if quality == .simple {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.55, isMetallic: false)
        } else if let texture = pieceTexture(base) {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: 0.5)
            m.metallic = .init(floatLiteral: 0)
            m.clearcoat = .init(floatLiteral: 0.45)
            m.clearcoatRoughness = .init(floatLiteral: 0.25)
            material = m
        } else {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.55, isMetallic: false)
        }
        materials[key] = material
        return material
    }

    /// One track piece, drawn once: x runs along the road (the seam at x = 0), y across it (lips at both edges).
    private static func pieceTexture(_ base: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-track-\(base.rgb)") { ctx, s in
            let lip = base.mixed(with: KitchenPalette.woodDark, amount: 0.12)
            let groove = base.mixed(with: KitchenPalette.chocolate, amount: 0.22)
            let shine = base.mixed(with: KitchenPalette.chalk, amount: 0.35)
            ctx.setFillColor(base.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // A soft sheen band down the middle of the piece, so the plastic isn't flat colour.
            ctx.setFillColor(shine.uiColor(alpha: 0.18).cgColor)
            ctx.fill(CGRect(x: 0, y: s * 0.3, width: s, height: s * 0.4))
            // The moulded lips along both edges, each with a groove on its inner side.
            for edge in [0, 1] as [CGFloat] {
                let y = edge == 0 ? 0 : s * 0.92
                ctx.setFillColor(lip.uiColor.cgColor)
                ctx.fill(CGRect(x: 0, y: y, width: s, height: s * 0.08))
                ctx.setFillColor(groove.uiColor.cgColor)
                ctx.fill(CGRect(x: 0, y: edge == 0 ? s * 0.08 : s * 0.905, width: s, height: s * 0.015))
            }
            // The seam where two pieces snap together: a dark joint with a light edge after it.
            ctx.setFillColor(groove.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: max(3, s * 0.014), height: s))
            ctx.setFillColor(shine.uiColor(alpha: 0.7).cgColor)
            ctx.fill(CGRect(x: max(3, s * 0.014), y: 0, width: max(2, s * 0.008), height: s))
        }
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
