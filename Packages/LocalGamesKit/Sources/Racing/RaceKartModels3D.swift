#if os(iOS)
import SwiftUI
import RealityKit
import GameCore

/// The 3D karts: a body, four wheels and a topping for every `KartBuild`, painted in the driver's colour, so
/// everyone sees the kart each player built. The model's forward is +x (like a 2D kart at heading 0), it is about
/// 26 long and 15 wide (the physics' collision circle is 11), and it sits on y = 0. The same shapes as the garage
/// drawing (`KartPreview`).
@MainActor
enum KartModel {
    /// Adds `build`'s parts to `chassis`, painted with `paint`. Returns the height of the body's top (where the
    /// cherry sits; the boost flames and sparks stay at the back whatever the body).
    @discardableResult
    static func addParts(to chassis: Entity, build: KartBuild, paint: SimpleMaterial) -> Float {
        let top = addBody(build.body, to: chassis, paint: paint)
        addWheels(build.wheels, to: chassis)
        addTopping(build.topping, to: chassis, top: top)
        return top
    }

    // MARK: Materials

    private static func lit(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, roughness: Float = 0.6,
                            metal: Bool = false) -> SimpleMaterial {
        SimpleMaterial(color: UIColor(red: r, green: g, blue: b, alpha: 1), roughness: .float(roughness), isMetallic: metal)
    }

    private static let white = lit(0.97, 0.97, 0.95, roughness: 0.3)
    private static let steel = lit(0.78, 0.8, 0.83, roughness: 0.25, metal: true)
    private static let dark = lit(0.12, 0.12, 0.13, roughness: 0.8)

    private static func put(_ mesh: MeshResource, _ material: SimpleMaterial, at position: SIMD3<Float>,
                            in parent: Entity, rotation: simd_quatf? = nil, scale: SIMD3<Float>? = nil) {
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.position = position
        if let rotation { e.orientation = rotation }
        if let scale { e.scale = scale }
        parent.addChild(e)
    }

    /// A cylinder's axis turned from +y to +z (across the kart), for wheels.
    private static let acrossKart = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
    /// A cylinder's axis turned from +y to +x (along the kart), for the pot lid.
    private static let alongKart = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])

    // MARK: Bodies

    private static func addBody(_ body: Int, to c: Entity, paint: SimpleMaterial) -> Float {
        switch body {
        case 1:   // Toaster: a tall rounded box, two dark slots, a slice of toast popping up and a lever.
            put(.generateBox(width: 24, height: 12, depth: 15, cornerRadius: 3.5), paint, at: [0, 9, 0], in: c)
            for x in [-4.5, 4.5] as [Float] {
                put(.generateBox(width: 7, height: 0.6, depth: 2.4, cornerRadius: 0.3), dark, at: [x, 15.1, 0], in: c)
            }
            put(.generateBox(width: 6, height: 7, depth: 1.8, cornerRadius: 1.2), lit(0.86, 0.62, 0.32, roughness: 0.9),
                at: [4.5, 17.5, 0], in: c)
            put(.generateBox(width: 2, height: 1.5, depth: 3, cornerRadius: 0.5), dark, at: [-6, 11, 8], in: c)
            return 15
        case 2:   // Teacup: a round cup on a saucer, tea inside, handle at the back.
            put(.generateCylinder(height: 1.4, radius: 11.5), white, at: [0, 4.5, 0], in: c)
            put(.generateCylinder(height: 9, radius: 8.5), paint, at: [0, 9.5, 0], in: c)
            put(.generateCylinder(height: 0.4, radius: 7.6), lit(0.62, 0.38, 0.2, roughness: 0.2), at: [0, 13.9, 0], in: c)
            put(.generateBox(width: 3.5, height: 6, depth: 2, cornerRadius: 1), paint, at: [-9.8, 10, 0], in: c)
            return 14
        case 3:   // Gravy Boat: a long low hull, a spout at the front and a curled handle at the back.
            put(.generateSphere(radius: 9), paint, at: [0, 7.5, 0], in: c, scale: [1.5, 0.55, 0.85])
            put(.generateCone(height: 7, radius: 3), paint, at: [14, 10, 0], in: c,
                rotation: simd_quatf(angle: -.pi / 2.6, axis: [0, 0, 1]))
            put(.generateBox(width: 2, height: 6, depth: 2, cornerRadius: 0.8), paint, at: [-13, 11, 0], in: c,
                rotation: simd_quatf(angle: 0.5, axis: [0, 0, 1]))
            put(.generateCylinder(height: 0.4, radius: 6), lit(0.55, 0.32, 0.16, roughness: 0.2), at: [0, 12.2, 0], in: c,
                scale: [1.6, 1, 0.9])
            return 12
        case 4:   // Butter Dish: a wide flat plate, a domed lid in the driver's colour and a knob.
            put(.generateBox(width: 27, height: 2.4, depth: 16, cornerRadius: 1.2), white, at: [0, 4.5, 0], in: c)
            put(.generateBox(width: 22, height: 6, depth: 13, cornerRadius: 3), paint, at: [0, 8.5, 0], in: c)
            put(.generateSphere(radius: 2.2), white, at: [0, 12.5, 0], in: c)
            return 13
        default:  // Lunchbox: a chunky box with a band, a latch and a carry handle.
            put(.generateBox(width: 25, height: 9, depth: 15, cornerRadius: 2), paint, at: [0, 7.5, 0], in: c)
            put(.generateBox(width: 25.4, height: 1, depth: 15.4), dark, at: [0, 8, 0], in: c)
            put(.generateBox(width: 2, height: 2.4, depth: 1, cornerRadius: 0.4), steel, at: [12.8, 8, 0], in: c)
            for x in [-4.5, 4.5] as [Float] {
                put(.generateBox(width: 1.2, height: 4, depth: 1.2), steel, at: [x, 13.5, 0], in: c)
            }
            put(.generateBox(width: 10.2, height: 1.2, depth: 1.6, cornerRadius: 0.5), steel, at: [0, 15.6, 0], in: c)
            return 12
        }
    }

    // MARK: Wheels

    private static func addWheels(_ wheels: Int, to c: Entity) {
        let spots: [(Float, Float)] = [(8.5, 8), (8.5, -8), (-8.5, 8), (-8.5, -8)]
        for (x, z) in spots {
            let wheel = Entity()
            wheel.position = [x, 3.6, z]
            switch wheels {
            case 1:   // Cookies, with chocolate chips on the outside face.
                put(.generateCylinder(height: 2.2, radius: 3.8), lit(0.86, 0.66, 0.4, roughness: 0.95), at: .zero,
                    in: wheel, rotation: acrossKart)
                let side: Float = z > 0 ? 1.2 : -1.2
                for (dx, dy) in [(1.4, 1.0), (-1.2, 1.6), (0.2, -1.6)] as [(Float, Float)] {
                    put(.generateSphere(radius: 0.55), lit(0.32, 0.18, 0.1), at: [dx, dy, side], in: wheel)
                }
            case 2:   // Meatballs.
                put(.generateSphere(radius: 3.7), lit(0.5, 0.26, 0.16, roughness: 0.9), at: .zero, in: wheel)
            case 3:   // Pink frosted donuts with a dark hole.
                put(.generateCylinder(height: 3, radius: 4), lit(0.98, 0.55, 0.72, roughness: 0.5), at: .zero,
                    in: wheel, rotation: acrossKart)
                put(.generateCylinder(height: 3.2, radius: 1.5), lit(0.35, 0.22, 0.15), at: .zero, in: wheel,
                    rotation: acrossKart)
            default:  // Bottle caps: red rims with a silver face.
                put(.generateCylinder(height: 2.4, radius: 3.5), lit(0.85, 0.15, 0.15, roughness: 0.35, metal: true),
                    at: .zero, in: wheel, rotation: acrossKart)
                put(.generateCylinder(height: 2.6, radius: 2.2), steel, at: .zero, in: wheel, rotation: acrossKart)
            }
            c.addChild(wheel)
        }
    }

    // MARK: Toppings

    private static func addTopping(_ topping: Int, to c: Entity, top: Float) {
        switch topping {
        case 1:   // Spoon Spoiler: a spoon standing up at the back, bowl to the sky.
            put(.generateBox(width: 1.2, height: 9, depth: 1.6, cornerRadius: 0.5), steel, at: [-11, top + 2, 0], in: c,
                rotation: simd_quatf(angle: 0.35, axis: [0, 0, 1]))
            put(.generateSphere(radius: 4), steel, at: [-12.8, top + 7, 0], in: c, scale: [0.7, 0.3, 1.5])
        case 2:   // Whisk Fan: a whisk lying back at the rear, its loops spread like a fan.
            put(.generateCylinder(height: 6, radius: 0.9), dark, at: [-12, top - 1, 0], in: c,
                rotation: simd_quatf(angle: .pi / 2.4, axis: [0, 0, 1]))
            for k in 0..<3 {
                let angle = Float(k - 1) * 0.5
                put(.generateBox(width: 0.6, height: 8, depth: 0.6), steel, at: [-15, top + 2, 0], in: c,
                    rotation: simd_quatf(angle: angle, axis: [1, 0, 0]))
            }
            put(.generateSphere(radius: 1.6), steel, at: [-15, top + 6, 0], in: c)
        case 3:   // Pot Lid: a round lid strapped to the front as a bumper, knob forward.
            put(.generateCylinder(height: 1.2, radius: 7), steel, at: [14, 7, 0], in: c, rotation: alongKart)
            put(.generateSphere(radius: 1.4), dark, at: [15.2, 7, 0], in: c)
        default:  // Cherry on top.
            put(.generateSphere(radius: 2.6), lit(0.86, 0.1, 0.18, roughness: 0.15), at: [0, top + 2.4, 0], in: c)
            put(.generateBox(width: 0.5, height: 3.4, depth: 0.5), lit(0.2, 0.55, 0.2), at: [0.6, top + 5.6, 0], in: c,
                rotation: simd_quatf(angle: -0.4, axis: [0, 0, 1]))
        }
    }
}
#endif
