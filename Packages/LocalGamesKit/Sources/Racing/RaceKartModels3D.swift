#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI

/// The 3D karts: a body, four wheels and a topping for every `KartBuild`, so everyone sees the kart each player
/// built. Bodies are lacquered toy paint in the driver's bright colour with deep-colour trims (the same toy-figure
/// finish as every other game's pieces), crockery is cream glaze, metal is the kitchen's steel, wheels are food,
/// and each kart carries the driver's shape mark on a cream enamel disc so colour is never the only cue.
///
/// The model's forward is +x (like a 2D kart at heading 0), it is about 26 long and 15 wide (the physics'
/// collision circle is 11), and it sits on y = 0. The same shapes as the garage drawing (`KartPreview`).
/// Meshes are built once per app and shared; materials come from the cached `KitchenMaterial` recipes.
@MainActor
enum KartModel {
    /// Adds `build`'s parts to `chassis`, painted in palette colour `colorIndex`. Returns the height of the body's
    /// top (where the cherry sits; the boost flames and sparks stay at the back whatever the body).
    @discardableResult
    static func addParts(to chassis: Entity, build: KartBuild, colorIndex: Int) -> Float {
        let paint = KitchenMaterial.toyPaint(player: colorIndex)
        let trim = KitchenMaterial.toyPaintDeep(player: colorIndex)
        let top = addBody(build.body, to: chassis, paint: paint, trim: trim)
        addMark(for: build.body, colorIndex: colorIndex, to: chassis)
        addWheels(build.wheels, to: chassis)
        addTopping(build.topping, to: chassis, top: top)
        return top
    }

    // MARK: Materials

    private static var ceramic: any RealityKit.Material { KitchenMaterial.ceramic() }
    private static var steel: any RealityKit.Material { KitchenMaterial.steel }
    private static var brushed: any RealityKit.Material { KitchenMaterial.steelBrushed }
    private static var rubber: any RealityKit.Material { KitchenMaterial.rubber }

    // MARK: Meshes (built once, shared by every kart)

    private static var meshCache: [String: MeshResource] = [:]

    private static func mesh(_ key: String, _ make: () -> MeshResource?) -> MeshResource? {
        if let hit = meshCache[key] { return hit }
        let made = make()
        if let made { meshCache[key] = made }
        return made
    }

    private static func box(_ w: Float, _ h: Float, _ d: Float, corner: Float = 0) -> MeshResource? {
        mesh("box-\(w)-\(h)-\(d)-\(corner)") { .generateBox(width: w, height: h, depth: d, cornerRadius: corner) }
    }

    private static func cylinder(_ h: Float, _ r: Float) -> MeshResource? {
        mesh("cyl-\(h)-\(r)") { .generateCylinder(height: h, radius: r) }
    }

    private static func sphere(_ r: Float) -> MeshResource? {
        mesh("sphere-\(r)") { .generateSphere(radius: r) }
    }

    private static func cone(_ h: Float, _ r: Float) -> MeshResource? {
        mesh("cone-\(h)-\(r)") { .generateCone(height: h, radius: r) }
    }

    private static func torus(_ major: Float, _ minor: Float) -> MeshResource? {
        mesh("torus-\(major)-\(minor)") { KitchenMeshes.torus(major: major, minor: minor, segments: 20, sides: 10) }
    }

    @discardableResult
    private static func put(_ mesh: MeshResource?, _ material: any RealityKit.Material, at position: SIMD3<Float>,
                            in parent: Entity, rotation: simd_quatf? = nil, scale: SIMD3<Float>? = nil) -> ModelEntity {
        let e = KitchenProps.model(mesh, material)
        e.position = position
        if let rotation { e.orientation = rotation }
        if let scale { e.scale = scale }
        parent.addChild(e)
        return e
    }

    /// A cylinder's axis turned from +y to +z (across the kart), for wheels.
    private static let acrossKart = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
    /// A cylinder's axis turned from +y to +x (along the kart), for the pot lid and the rear mark disc.
    private static let alongKart = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])

    // MARK: Bodies

    private static func addBody(_ body: Int, to c: Entity, paint: any RealityKit.Material,
                                trim: any RealityKit.Material) -> Float {
        switch body {
        case 1:   // Toaster: a tall rounded box under a brushed-steel top plate, two slots, toast popping up, a lever.
            put(box(24, 12, 15, corner: 3.5), paint, at: [0, 9, 0], in: c)
            put(box(20, 0.8, 11.5, corner: 0.4), brushed, at: [0, 15.1, 0], in: c)
            for x in [-4.5, 4.5] as [Float] {
                put(box(7, 0.4, 2.4, corner: 0.2), rubber, at: [x, 15.55, 0], in: c)
            }
            put(box(6, 7, 1.8, corner: 1.2), KitchenMaterial.matteFood(KitchenPalette.crust), at: [4.5, 18, 0], in: c)
            put(box(2, 1.5, 3, corner: 0.5), trim, at: [-6, 11, 8], in: c)
            return 15.5
        case 2:   // Teacup: a round cup on a cream saucer, tea inside, handle at the back.
            put(cylinder(1.4, 11.5), ceramic, at: [0, 4.5, 0], in: c)
            put(cylinder(9, 8.5), paint, at: [0, 9.5, 0], in: c)
            put(cylinder(0.4, 7.6), KitchenMaterial.glazedFood(KitchenPalette.syrup), at: [0, 13.9, 0], in: c)
            put(torus(2.6, 0.9), paint, at: [-9.6, 10, 0], in: c)   // a ring upright along the kart, half sunk in the cup
            return 14
        case 3:   // Gravy Boat: a long low hull, a spout at the front and a curled handle at the back.
            put(sphere(9), paint, at: [0, 7.5, 0], in: c, scale: [1.5, 0.55, 0.85])
            put(cone(7, 3), paint, at: [14, 10, 0], in: c, rotation: simd_quatf(angle: -.pi / 2.6, axis: [0, 0, 1]))
            put(box(2, 6, 2, corner: 0.8), trim, at: [-13, 11, 0], in: c, rotation: simd_quatf(angle: 0.5, axis: [0, 0, 1]))
            put(cylinder(0.4, 6), KitchenMaterial.glazedFood(KitchenPalette.chocolate.mixed(with: KitchenPalette.syrup, amount: 0.5)),
                at: [0, 12.2, 0], in: c, scale: [1.6, 1, 0.9])
            return 12
        case 4:   // Butter Dish: a wide cream plate, a domed lid in the driver's colour and a cream knob.
            put(box(27, 2.4, 16, corner: 1.2), ceramic, at: [0, 4.5, 0], in: c)
            put(box(22, 6, 13, corner: 3), paint, at: [0, 8.5, 0], in: c)
            put(sphere(2.2), ceramic, at: [0, 12.5, 0], in: c)
            return 13
        default:  // Lunchbox: a chunky box with a deep-colour band, a steel latch and a carry handle.
            put(box(25, 9, 15, corner: 2), paint, at: [0, 7.5, 0], in: c)
            put(box(25.4, 1, 15.4), trim, at: [0, 8, 0], in: c)
            put(box(2, 2.4, 1, corner: 0.4), steel, at: [12.8, 8, 0], in: c)
            for x in [-4.5, 4.5] as [Float] {
                put(box(1.2, 4, 1.2), steel, at: [x, 13.5, 0], in: c)
            }
            put(box(10.2, 1.2, 1.6, corner: 0.5), rubber, at: [0, 15.6, 0], in: c)
            return 12
        }
    }

    // MARK: Shape mark

    /// Where each body wears its mark: on a flat part of the roof, or (the toaster, whose roof is all slots) on the
    /// back, where the chase camera sees it.
    private static func markSpot(_ body: Int) -> (position: SIMD3<Float>, radius: Float, onBack: Bool) {
        switch body {
        case 1: return ([-12.1, 9, 0], 2.3, true)
        case 2: return ([4.6, 14.15, 0], 2.2, false)
        case 3: return ([4.8, 12.5, 0], 2.0, false)
        case 4: return ([5.5, 11.55, 0], 2.2, false)
        default: return ([8, 12.05, 0], 2.2, false)
        }
    }

    /// The driver's shape mark in their deep colour on a cream enamel disc.
    private static func addMark(for body: Int, colorIndex: Int, to c: Entity) {
        let spot = markSpot(body)
        let disc = Entity()
        disc.position = spot.position
        // A disc facing up, its mark's top toward the front (+x), or facing back (-x), the mark upright.
        if spot.onBack { disc.orientation = alongKart }
        c.addChild(disc)
        put(cylinder(0.3, spot.radius), KitchenMaterial.enamel(tint: KitchenPalette.chalk), at: .zero, in: disc)
        let symbol = PlayerTint.markSymbol(forIndex: colorIndex)
        guard let texture = KitchenTextures.markDecal(symbol: symbol) else { return }
        let size = spot.radius * 1.5
        let decal = put(mesh("markPlane-\(size)") { .generatePlane(width: size, height: size) },
                        KitchenMaterial.unlitTexture(texture, tint: PlayerTint(buttonIndex: colorIndex).hex, key: symbol),
                        at: [0, 0.17, 0], in: disc)
        // The plane faces +z with the image's top at +y. Lay it along the disc's face (local +y) with its top toward
        // the disc's local +x: the kart's front on a roof, straight up once the disc is turned to face back. Either
        // way the image's right lands on +z, the chase camera's right, so the mark is never mirrored.
        decal.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0]) * simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        decal.components.set(DynamicLightShadowComponent(castsShadow: false))
    }

    // MARK: Wheels

    private static func addWheels(_ wheels: Int, to c: Entity) {
        let spots: [(Float, Float)] = [(8.5, 8), (8.5, -8), (-8.5, 8), (-8.5, -8)]
        for (x, z) in spots {
            let wheel = Entity()
            wheel.position = [x, 3.6, z]
            let side: Float = z > 0 ? 1 : -1
            switch wheels {
            case 1:   // Cookies, with chocolate chips on the outside face.
                put(cylinder(2.2, 3.8), KitchenMaterial.matteFood(KitchenPalette.cookie), at: .zero, in: wheel,
                    rotation: acrossKart)
                let chip = KitchenMaterial.matteFood(KitchenPalette.chocolate)
                for (dx, dy) in [(1.4, 1.0), (-1.2, 1.6), (0.2, -1.6)] as [(Float, Float)] {
                    put(box(0.9, 0.9, 0.5, corner: 0.2), chip, at: [dx, dy, side * 1.15], in: wheel)
                }
            case 2:   // Meatballs.
                put(sphere(3.7), KitchenMaterial.matteFood(HexColor(0x7A4630)), at: .zero, in: wheel)
            case 3:   // Donuts: a baked ring with pink icing on the outer face.
                put(torus(2.5, 1.5), KitchenMaterial.matteFood(KitchenPalette.crust), at: .zero, in: wheel)
                put(torus(2.5, 1.25), KitchenMaterial.glazedFood(KitchenPalette.glazes[2]), at: [0, 0, side * 0.45],
                    in: wheel)
            default:  // Bottle caps: tomato enamel rims with a steel face.
                put(cylinder(2.4, 3.5), KitchenMaterial.enamel(tint: KitchenPalette.tomato), at: .zero, in: wheel,
                    rotation: acrossKart)
                put(cylinder(2.6, 2.2), steel, at: .zero, in: wheel, rotation: acrossKart)
            }
            c.addChild(wheel)
        }
    }

    // MARK: Toppings

    private static func addTopping(_ topping: Int, to c: Entity, top: Float) {
        switch topping {
        case 1:   // Spoon Spoiler: a spoon standing up at the back, bowl to the sky.
            put(box(1.2, 9, 1.6, corner: 0.5), steel, at: [-11, top + 2, 0], in: c,
                rotation: simd_quatf(angle: 0.35, axis: [0, 0, 1]))
            put(sphere(4), steel, at: [-12.8, top + 7, 0], in: c, scale: [0.7, 0.3, 1.5])
        case 2:   // Whisk Fan: a whisk lying back at the rear, its loops spread like a fan.
            put(cylinder(6, 0.9), KitchenMaterial.wood(.dark), at: [-12, top - 1, 0], in: c,
                rotation: simd_quatf(angle: .pi / 2.4, axis: [0, 0, 1]))
            for k in 0..<3 {
                let angle = Float(k - 1) * 0.5
                put(box(0.6, 8, 0.6), steel, at: [-15, top + 2, 0], in: c,
                    rotation: simd_quatf(angle: angle, axis: [1, 0, 0]))
            }
            put(sphere(1.6), steel, at: [-15, top + 6, 0], in: c)
        case 3:   // Pot Lid: a round lid strapped to the front as a bumper, knob forward.
            put(cylinder(1.2, 7), brushed, at: [14, 7, 0], in: c, rotation: alongKart)
            put(sphere(1.4), KitchenMaterial.wood(.dark), at: [15.2, 7, 0], in: c)
        default:  // Cherry on top.
            put(sphere(2.6), KitchenMaterial.glazedFood(KitchenPalette.tomato), at: [0, top + 2.4, 0], in: c)
            put(box(0.5, 3.4, 0.5), KitchenMaterial.matteFood(KitchenPalette.leaf), at: [0.6, top + 5.6, 0], in: c,
                rotation: simd_quatf(angle: -0.4, axis: [0, 0, 1]))
        }
    }
}
#endif
