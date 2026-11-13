#if os(iOS)
import RealityKit
import UIKit

/// A real kitchen round the play area, so a game sits on a counter in a room instead of floating in a void: a
/// worktop, a tiled backsplash, plastered walls, painted wall cabinets, a bright window on the back wall with a
/// soft pool of its light, everyday things standing along the back of the counter, and a faint haze in front of
/// all of it so the play area stays the sharpest, most colourful thing on screen.
///
///     let room = KitchenRoom.build(around: [380, 240], unit: 4)   // play area half size (x, z), 1 cm = 4 units
///     root.addChild(room)                                          // centred on the play area, worktop at y = 0
///
/// Frame: the room is built round the origin with the worktop's top surface at y = 0, the back wall toward -Z
/// (a camera at +Z looking toward -Z sees it), so position the returned entity at the play area's centre (y =
/// the table top) and turn it about +Y if the camera looks another way. The back wall stands at
/// z = -(halfExtent.y + gap), where gap is `KitchenRoomPlan.wallGap(requested: wallGap, halfExtent:, unit:)`
/// (at least 46 cm, room for the props). Nothing is ever placed inside the play area.
///
/// `unit` is the size of 1 cm in the scene for the room's furniture and props, so the room's scale is a choice:
/// about 3-5 for a 7 m wide Kickabout board, so a kettle stands about as tall as a figure. The worktop is a flat
/// quad at y = 0: pass `counter: .none` if the scene keeps its own table at that height (two surfaces at one
/// height flicker).
///
/// Everything follows the graphics tier: fewer props, no cabinet doors and no haze or glass on low phones. The
/// room is static and casts no shadows; build it once in set-up, never per frame.
@MainActor
public enum KitchenRoom {
    /// The worktop under the play area and along the walls.
    public enum Counter: Sendable, Hashable {
        /// Light butcher-block wood with grain.
        case butcherBlock
        /// Pale flecked stone.
        case stone
        /// No worktop (the scene has its own table at y = 0).
        case none
    }

    /// Builds the room. See the type's notes for the frame and scale.
    /// - Parameters:
    ///   - halfExtent: half the play area's size (x, z) in scene units, including everything the game draws at
    ///     its edges (frames, goals); walls, props and haze stay outside it.
    ///   - unit: scene units per centimetre for the room's furniture and props.
    ///   - enclosure: which walls (`.back` for fixed tabletop cameras, `.all` for a camera that turns round).
    ///   - counter: the worktop, or `.none`.
    ///   - wallGap: gap from the play area to each wall (scene units); nil picks one, never less than the props
    ///     need.
    ///   - cabinetTint: wall cabinet paint (`KitchenPalette.cabinet` sage or `.cabinetCream`); nil for none.
    ///   - window: a window in the middle of the back wall.
    ///   - props: everyday things along the walls (thinned on lower tiers).
    ///   - haze: the soft veil in front of the walls (off on low phones whatever this says).
    ///   - seed: varies which prop stands where.
    @discardableResult
    public static func build(around halfExtent: SIMD2<Float>, unit: Float, enclosure: KitchenRoomEnclosure = .back,
                             counter: Counter = .butcherBlock, wallGap: Float? = nil,
                             cabinetTint: HexColor? = KitchenPalette.cabinet, window: Bool = true, props: Bool = true,
                             haze: Bool = true, seed: Int = 0) -> Entity {
        let root = Entity()
        root.name = "kitchenRoom"
        let u = max(unit, 1e-4)
        let half = SIMD2<Float>(max(halfExtent.x, 0), max(halfExtent.y, 0))
        let gap = KitchenRoomPlan.wallGap(requested: wallGap, halfExtent: half, unit: u)
        let walls = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: enclosure, unit: u)

        if counter != .none {
            root.addChild(worktop(counter, walls: walls, halfExtent: half, gap: gap, enclosure: enclosure, unit: u))
        }
        for (index, wall) in walls.enumerated() {
            root.addChild(buildWall(wall, index: index, unit: u, cabinetTint: cabinetTint, window: window,
                                    props: props, haze: haze, seed: seed))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: Worktop

    private static func worktop(_ counter: Counter, walls: [KitchenRoomPlan.Wall], halfExtent: SIMD2<Float>, gap: Float,
                                enclosure: KitchenRoomEnclosure, unit u: Float) -> Entity {
        let dx = halfExtent.x + gap, dz = halfExtent.y + gap
        let minX: Float, maxX: Float, maxZ: Float
        switch enclosure {
        case .back:
            let length = walls.first?.length ?? 2 * dx
            minX = -length / 2
            maxX = length / 2
            maxZ = halfExtent.y + max(2 * halfExtent.y, 300 * u)
        case .backAndSides:
            minX = -dx
            maxX = dx
            maxZ = dz + 2 * halfExtent.y
        case .all:
            minX = -dx
            maxX = dx
            maxZ = dz
        }
        let uvSize: Float = counter == .stone ? 80 * u : 60 * u
        let material: any RealityKit.Material = counter == .stone
            ? KitchenMaterial.stone()
            : KitchenMaterial.wood(.light, grain: true)
        let top = KitchenProps.model(KitchenMeshes.floorQuad(min: [minX, -dz], max: [maxX, maxZ], y: 0, uvSize: uvSize),
                                     material, name: "worktop")
        let holder = Entity()
        holder.name = "worktop"
        holder.addChild(top)
        return holder
    }

    // MARK: Walls

    private static func buildWall(_ wall: KitchenRoomPlan.Wall, index: Int, unit u: Float, cabinetTint: HexColor?,
                                  window: Bool, props: Bool, haze: Bool, seed: Int) -> Entity {
        typealias Size = KitchenRoomPlan.Size
        let profile = GraphicsSettings.profile
        let e = Entity()
        e.name = "wall"
        e.position = [wall.centre.x, 0, wall.centre.y]
        e.orientation = simd_quatf(angle: wall.yaw, axis: [0, 1, 0])
        let length = wall.length

        // Tiles up to the cabinets, plaster above, a wooden upstand where the tiles meet the worktop.
        e.addChild(KitchenProps.model(KitchenMeshes.wallQuad(width: length, bottom: 0, top: Size.backsplash * u, uvSize: 30 * u),
                                      KitchenMaterial.wallTiles(), name: "backsplash"))
        e.addChild(KitchenProps.model(KitchenMeshes.wallQuad(width: length, bottom: Size.backsplash * u,
                                                             top: Size.wallHeight * u, uvSize: 100 * u),
                                      KitchenMaterial.plaster(), name: "plaster"))
        let upstand = KitchenProps.model(.generateBox(width: length, height: 3 * u, depth: 2 * u, cornerRadius: 0.6 * u),
                                         KitchenMaterial.wood(.dark), name: "upstand")
        upstand.position = [0, 1.5 * u, 1 * u]
        e.addChild(upstand)

        if let cabinetTint {
            for run in KitchenRoomPlan.cabinetRuns(for: wall, unit: u) {
                e.addChild(cabinets(run: run, tint: cabinetTint, unit: u, profile: profile))
            }
        }
        if wall.hasWindow && window {
            e.addChild(windowUnit(unit: u))
            if profile.atmosphere {
                let pool = KitchenAtmosphere.lightPool(width: Size.windowWidth * 1.5 * u, depth: 70 * u)
                pool.position = [0, 0.05 * u, 30 * u]
                e.addChild(pool)
            }
        }
        if props {
            let turn = abs(seed)
            let slots = KitchenRoomPlan.propSlots(for: wall, unit: u)
            for (i, x) in slots.enumerated() where profile.includesProp(at: i) {
                let pick = (i + turn * 5 + index * 3) % catalogueCount
                let prop = counterProp(pick, unit: u)
                let jitter = Float(((i * 7 + turn * 3 + index) % 5) - 2)
                prop.position = [x + jitter * 1.5 * u, 0, (15 + jitter) * u]
                prop.orientation = simd_quatf(angle: jitter * 0.12, axis: [0, 1, 0])
                e.addChild(prop)
            }
        }
        if haze {
            let veil = KitchenAtmosphere.hazeSheet(width: length, height: Size.wallHeight * u)
            veil.position = [0, 0, (Size.propStrip + 6) * u]
            e.addChild(veil)
        }
        return e
    }

    /// One run of wall cabinets from `run.lowerBound` to `run.upperBound` (local x): a carcass with doors (and,
    /// on the high tier, knobs) on its front. Low phones get the carcass alone.
    private static func cabinets(run: ClosedRange<Float>, tint: HexColor, unit u: Float, profile: GraphicsProfile) -> Entity {
        typealias Size = KitchenRoomPlan.Size
        let e = Entity()
        e.name = "cabinets"
        let width = run.upperBound - run.lowerBound
        let mid = (run.lowerBound + run.upperBound) / 2
        let bottom = Size.cabinetBottom * u, height = Size.cabinetHeight * u, depth = Size.cabinetDepth * u
        let carcass = KitchenProps.model(.generateBox(width: width, height: height, depth: depth, cornerRadius: 0.8 * u),
                                         KitchenMaterial.paintedWood(tint: tint.mixed(with: KitchenPalette.woodDark, amount: 0.12)),
                                         name: "carcass")
        carcass.position = [mid, bottom + height / 2, depth / 2]
        e.addChild(carcass)
        guard profile.tier >= .standard else { return e }
        let doorPaint = KitchenMaterial.paintedWood(tint: tint)
        let knob = KitchenMaterial.steel
        let seam = 0.6 * u, thickness = 1.6 * u
        var x = run.lowerBound
        for (k, w) in KitchenRoomPlan.doorWidths(length: width, target: Size.doorWidth * u).enumerated() {
            let door = KitchenProps.model(.generateBox(width: w - seam, height: height - seam * 2, depth: thickness,
                                                       cornerRadius: 0.5 * u),
                                          doorPaint, name: "door")
            door.position = [x + w / 2, bottom + height / 2, depth + thickness / 2]
            e.addChild(door)
            if profile.tier == .high {
                let k0 = model(.generateSphere(radius: 1.1 * u), knob)
                let side: Float = k % 2 == 0 ? 1 : -1
                k0.position = [x + w / 2 + side * (w / 2 - 5 * u), bottom + 7 * u, depth + thickness + 0.8 * u]
                e.addChild(k0)
            }
            x += w
        }
        return e
    }

    /// The window in the middle of the back wall: a cream painted frame with a cross bar, a pale sky in the top
    /// panes and a hint of garden in the bottom ones (unlit, so it always reads as bright daylight), and a sill.
    private static func windowUnit(unit u: Float) -> Entity {
        typealias Size = KitchenRoomPlan.Size
        let e = Entity()
        e.name = "window"
        let w = Size.windowWidth * u, bottom = Size.windowBottom * u, top = Size.windowTop * u
        let h = top - bottom, midY = (bottom + top) / 2
        let frame = KitchenMaterial.paintedWood(tint: KitchenPalette.cabinetCream)
        let bar: Float = 5 * u, mullion: Float = 2.6 * u, depth: Float = 4 * u

        // Panes first (just in front of the plaster), upper and lower halves.
        let sky = KitchenMaterial.unlit(KitchenPalette.windowSky.mixed(with: KitchenPalette.chalk, amount: 0.3))
        let garden = KitchenMaterial.unlit(KitchenPalette.windowSky.mixed(with: KitchenPalette.leaf, amount: 0.22))
        let upper = model(.generatePlane(width: w - bar, height: h / 2), sky)
        upper.position = [0, midY + h / 4, 0.3 * u]
        e.addChild(upper)
        let lower = model(.generatePlane(width: w - bar, height: h / 2), garden)
        lower.position = [0, midY - h / 4, 0.3 * u]
        e.addChild(lower)

        func piece(_ size: SIMD3<Float>, _ at: SIMD3<Float>) {
            let p = model(.generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: min(size.x, size.y) * 0.2), frame)
            p.position = at
            e.addChild(p)
        }
        piece([w + bar, bar, depth], [0, top, depth / 2])                  // head
        piece([w + bar, bar, depth], [0, bottom, depth / 2])               // bottom rail
        piece([bar, h, depth], [-w / 2, midY, depth / 2])                  // jambs
        piece([bar, h, depth], [w / 2, midY, depth / 2])
        piece([mullion, h, depth * 0.7], [0, midY, depth * 0.35])          // cross bars
        piece([w, mullion, depth * 0.7], [0, midY, depth * 0.35])
        // The sill, standing proud of the wall.
        piece([w + 12 * u, 2.2 * u, 9 * u], [0, bottom - bar / 2 - 1.1 * u, 4.5 * u])
        return e
    }

    // MARK: Counter props

    private static let catalogueCount = 12

    /// The props that stand along the back of the counter, in a fixed order the seed rotates through.
    private static func counterProp(_ pick: Int, unit u: Float) -> Entity {
        switch pick {
        case 0:
            return KitchenProps.kettle(unit: u)
        case 1:
            return KitchenProps.cerealBox(unit: u, tint: KitchenPalette.butter)
        case 2:
            return KitchenProps.jar(unit: u, fill: KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25))
        case 3:
            return KitchenProps.mugStack(unit: u, count: 3)
        case 4:
            return KitchenProps.utensilCrock(unit: u)
        case 5:
            let e = Entity()
            e.name = "breadBoard"
            e.addChild(KitchenProps.choppingBoard(unit: u * 0.8))
            let loaf = KitchenProps.breadLoaf(unit: u * 0.8)
            loaf.position = [-1.5 * u, 1.6 * u, 0]
            e.addChild(loaf)
            return e
        case 6:
            return KitchenProps.pottedHerb(unit: u)
        case 7:
            return KitchenProps.jar(unit: u, fill: KitchenPalette.terracottaPot, level: 0.55, height: 13, radius: 5.5)
        case 8:
            return KitchenProps.toaster(unit: u)
        case 9:
            return KitchenProps.plateStack(unit: u, count: 4)
        case 10:
            let e = Entity()
            e.name = "fruitBowl"
            e.addChild(KitchenProps.bowl(unit: u, tint: KitchenPalette.glazes[3]))
            for (k, p) in [SIMD3<Float>(-2.2, 2.0, 0.6), SIMD3<Float>(2.0, 2.4, -0.8)].enumerated() {
                let lemon = KitchenProps.lemon(unit: u * 0.9)
                lemon.position = p * u
                lemon.orientation = simd_quatf(angle: Float(k) * 1.4 + 0.3, axis: [0, 1, 0])
                e.addChild(lemon)
            }
            return e
        default:
            return KitchenProps.canister(unit: u, tint: KitchenPalette.glazes[2].mixed(with: KitchenPalette.ceramic, amount: 0.5))
        }
    }

    private static func model(_ mesh: MeshResource?, _ material: any RealityKit.Material) -> ModelEntity {
        KitchenProps.model(mesh, material)
    }
}
#endif
