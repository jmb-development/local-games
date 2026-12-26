#if os(iOS)
import RealityKit
import UIKit
import simd
import AppUI

/// The things every map has beside its spaces: the golden spoon on its stand, the pantry stall and the Mouse. Each is
/// its own entity (they move, hop or change), standing on y = 0 and facing +z.
@MainActor
enum MapProps {
    typealias Place = KitchenGeometry.Place

    static let goldColour = HexColor(0xEFAF2A)

    /// Polished gold: warm enough to read as gold with no reflections to lean on.
    static var gold: any RealityKit.Material {
        guard KitchenMaterial.quality != .simple else { return KitchenMaterial.enamel(tint: goldColour) }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: UIColor(red: goldColour.red, green: goldColour.green, blue: goldColour.blue, alpha: 1))
        m.metallic = .init(floatLiteral: 0.55)
        m.roughness = .init(floatLiteral: 0.24)
        m.clearcoat = .init(floatLiteral: 0.9)
        m.clearcoatRoughness = .init(floatLiteral: 0.08)
        return m
    }

    /// The golden spoon standing up in an egg cup, with a glowing ring on the ground round it. Its "spoon" child is
    /// the part that turns.
    static func goldenSpoon() -> Entity {
        let root = Entity()
        root.name = "goldenSpoon"
        var cup = KitchenBatch()
        cup.add("cup", KitchenMaterial.ceramic()) {
            $0.lathe([[0, 0], [3.3, 0], [3.6, 0.3], [2.6, 0.9], [1.1, 1.5], [1.0, 2.6], [2.4, 3.6], [3.4, 5.0], [3.6, 6.4],
                      [3.3, 6.4], [2.8, 4.9], [0, 4.2]], segments: 28)
        }
        root.addChild(cup.entity(name: "cup", shadows: true))
        var spoon = KitchenBatch()
        spoon.add("gold", gold) {
            $0.tube([[0, 4, 0], [0, 8, 0], [0, 12.4, 0]], radius: 0.6, sides: 12)
            $0.sphere(radius: 3, segments: 28, rings: 18, place: Place(at: [0, 15.6, 0], scale: [0.86, 1.28, 0.36]))
        }
        spoon.add("goldBowl", KitchenMaterial.enamel(tint: goldColour.mixed(with: KitchenPalette.syrup, amount: 0.45))) {
            $0.sphere(radius: 2.35, segments: 24, rings: 14, place: Place(at: [0, 15.75, 0.62], scale: [0.84, 1.28, 0.24]))
        }
        root.addChild(spoon.entity(name: "spoon", shadows: true))
        root.addChild(ring(radius: 6, colour: goldColour, isPainted: true))
        return root
    }

    /// A bright ring lying on the ground: the golden spoon, whose turn it is.
    static func ring(radius: Float, width: Float = 0.75, colour: HexColor, isPainted: Bool = false) -> Entity {
        let paint = isPainted ? KitchenMaterial.toyPaint(colour) : KitchenMaterial.unlit(colour)
        let e = KitchenProps.model(KitchenMeshes.ring(radius: radius, width: width), paint, name: "ring")
        e.position.y = 0.25
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// The pantry stall: a wooden counter of jars under a striped awning.
    static func pantry() -> Entity {
        var b = KitchenBatch()
        b.add("wood", KitchenMaterial.wood(.light)) { $0.box([13, 6, 6], corner: 0.5, place: Place(at: [0, 3, 0])) }
        b.add("woodDark", KitchenMaterial.wood(.dark)) {
            $0.box([14.6, 0.9, 7.8], corner: 0.3, place: Place(at: [0, 6.4, 0.4]))
            for x in [Float(-6.5), 6.5] { $0.cylinder(radius: 0.45, height: 9.2, place: Place(at: [x, 11.4, -2.6])) }
            for y in [Float(2.1), 4.1] { $0.box([13.1, 0.16, 6.1], place: Place(at: [0, y, 0])) }
        }
        let tip = simd_quatf(angle: 0.32, axis: [1, 0, 0])
        for k in 0..<8 {
            let colour = k % 2 == 0 ? KitchenPalette.tomato : KitchenPalette.chalk
            b.add("awning\(k % 2)", KitchenMaterial.matteFood(colour)) {
                let x = -6.4 + Float(k) * 1.83
                $0.box([1.86, 0.5, 9.2], corner: 0.15, place: Place(at: [x, 15.6, -0.4], turn: tip))
                // The scalloped edge.
                $0.cylinder(radius: 0.93, height: 0.45, segments: 16,
                            place: Place(at: [x, 13.9, 4.0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
        let jars: [(HexColor, Float)] = [(KitchenPalette.glazes[0], 3.3), (KitchenPalette.leaf, 2.7), (HexColor(0xE8833A), 3.7),
                                         (SpacePieces.Paint.jam, 3.0)]
        for (k, jar) in jars.enumerated() {
            let at = SIMD3<Float>(-4.7 + Float(k) * 3.1, 6.85, 0.8)
            b.add("jar\(k)", KitchenMaterial.glazedFood(jar.0)) {
                $0.lathe([[0, 0], [1.15, 0], [1.3, 0.2], [1.3, jar.1 - 0.3], [1.1, jar.1], [0, jar.1]], segments: 18, place: Place(at: at))
            }
            b.add("lids", KitchenMaterial.wood(.raw)) {
                $0.cylinder(radius: 1.2, height: 0.8, segments: 18, place: Place(at: at + [0, jar.1 + 0.4, 0]))
            }
        }
        return b.entity(name: "pantry", shadows: true)
    }

    /// The Mouse, sitting up with its cheese.
    static func mouse() -> Entity {
        var b = KitchenBatch()
        let fur = HexColor(0x9C9189), pink = HexColor(0xE9A29E)
        b.add("fur", KitchenMaterial.matteFood(fur)) {
            $0.sphere(radius: 3, segments: 26, rings: 18, place: Place(at: [0, 3, -0.6], scale: [0.95, 1.02, 1.05]))
            $0.sphere(radius: 2.3, segments: 26, rings: 18, place: Place(at: [0, 6.4, 1.0], scale: [1, 0.92, 1.1]))
            $0.sphere(radius: 1.0, segments: 18, rings: 12, place: Place(at: [0, 5.95, 3.1], scale: [0.95, 0.8, 1.1]))
            for x in [Float(-1), 1] {
                $0.sphere(radius: 1.7, segments: 20, rings: 14, place: Place(at: [x * 2.0, 8.5, 0.2], scale: [1, 1, 0.3]))
                $0.sphere(radius: 0.75, segments: 14, rings: 10, place: Place(at: [x * 1.7, 3.5, 2.0], scale: [0.9, 1.3, 1]))
            }
        }
        b.add("pink", KitchenMaterial.matteFood(pink)) {
            for x in [Float(-1), 1] {
                $0.sphere(radius: 1.2, segments: 18, rings: 12, place: Place(at: [x * 2.0, 8.45, 0.6], scale: [1, 1, 0.22]))
                $0.sphere(radius: 0.95, segments: 16, rings: 10, place: Place(at: [x * 1.7, 0.5, 1.6], scale: [0.9, 0.55, 1.5]))
            }
            $0.sphere(radius: 0.42, segments: 14, rings: 10, place: Place(at: [0, 6.25, 4.15]))
            $0.tube([[0, 1.2, -3.2], [-1.6, 0.6, -5], [-4, 0.7, -5.8], [-6.2, 1.8, -5], [-6.8, 3.4, -4]], radius: 0.34, reference: [0, 1, 0])
        }
        b.add("eyes", KitchenMaterial.enamel(tint: KitchenPalette.rubber)) {
            for x in [Float(-1), 1] { $0.sphere(radius: 0.36, segments: 14, rings: 10, place: Place(at: [x * 0.95, 7.0, 3.0])) }
        }
        b.add("cheese", KitchenMaterial.matteFood(HexColor(0xF2C94E))) {
            $0.plate([[-3.4, 0], [3.4, -1.9], [3.4, 1.9]], height: 2.6, place: Place(at: [3.4, 0, 3.6], turn: simd_quatf(angle: 0.5, axis: [0, 1, 0])))
        }
        return b.entity(name: "mouse", shadows: true)
    }

    /// A pat of butter, for buttered fingers.
    static func butterPat() -> Entity {
        var b = KitchenBatch()
        b.add("butter", KitchenMaterial.glazedFood(KitchenPalette.butter)) {
            $0.box([3.6, 1.5, 2.6], corner: 0.4, place: Place(turn: simd_quatf(angle: 0.25, axis: [0, 0, 1])))
            for (x, y) in [(Float(-1.1), Float(-1.4)), (0.3, -1.0), (1.2, -1.5)] {
                $0.sphere(radius: 0.42, segments: 12, rings: 8, place: Place(at: [x, y, 0.4], scale: [0.8, 1.4, 0.8]))
            }
        }
        let e = b.entity(name: "butterPat")
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// A jam trap: a sticky puddle with a little flag in the colour of whoever laid it.
    static func jamTrap(_ colour: HexColor) -> Entity {
        var b = KitchenBatch()
        b.add("jam", KitchenMaterial.glazedFood(SpacePieces.Paint.jam)) {
            $0.sphere(radius: 3.4, segments: 24, rings: 10, place: Place(at: [0, 0.2, 0], scale: [1.1, 0.16, 1]))
            for (a, d, r) in [(Float(0.5), Float(3.5), Float(1.0)), (2.2, 3.6, 0.8), (3.9, 3.4, 1.1), (5.3, 3.7, 0.7)] {
                $0.sphere(radius: r, segments: 14, rings: 8, place: Place(at: [cos(a) * d, 0.15, sin(a) * d], scale: [1.1, 0.3, 1]))
            }
        }
        b.add("stick", KitchenMaterial.wood(.light)) { $0.cylinder(radius: 0.2, height: 5.4, segments: 10, place: Place(at: [-2.4, 2.7, -1.6])) }
        b.add("flag", KitchenMaterial.toyPaint(colour)) {
            $0.box([2.6, 1.7, 0.16], corner: 0.06, place: Place(at: [-1.1, 4.4, -1.6]))
        }
        return b.entity(name: "jamTrap", shadows: true)
    }

    /// A chunky arrow lying flat, pointing along +x from the origin: a way on at a fork.
    static func arrow(length: Float = 9.5, colour: HexColor) -> Entity {
        var b = KitchenBatch()
        let head = length * 0.62, w = length * 0.13, wing = length * 0.27
        b.add("arrow", KitchenMaterial.toyPaint(colour)) {
            $0.plate([[0, -w], [head, -w], [head, -wing], [length, 0], [head, wing], [head, w], [0, w]], height: 0.7)
        }
        return b.entity(name: "arrow")
    }
}
#endif
