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
        var b = stall(KitchenPalette.tomato)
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

    /// The lemonade stand: the same stall in lemon stripes, with a jug, two glasses and lemons on it.
    static func lemonadeStand() -> Entity {
        let lemon = HexColor(0xF6CF3F), drink = HexColor(0xF9E08A)
        var b = stall(lemon)
        b.add("jug", KitchenMaterial.glazedFood(drink)) {
            $0.lathe([[0, 0], [1.7, 0], [1.9, 0.4], [1.6, 3.2], [1.9, 4.6], [0, 4.6]], segments: 20, place: Place(at: [-3.6, 6.85, 0.8]))
            for x in [Float(0.2), 2.4] { $0.lathe([[0, 0], [0.8, 0], [1.05, 2.2], [0, 2.2]], segments: 16, place: Place(at: [x, 6.85, 1.8])) }
        }
        b.add("jugHandle", KitchenMaterial.ceramic()) {
            $0.tube([[-5.3, 10.6, 0.8], [-6.6, 9.9, 0.8], [-6.5, 8.4, 0.8], [-5.2, 7.9, 0.8]], radius: 0.32, sides: 10, reference: [0, 0, 1])
            for x in [Float(0.2), 2.4] { $0.tube([[x, 7.6, 1.8], [x + 0.5, 10.2, 1.8]], radius: 0.14, sides: 8, reference: [0, 0, 1]) }
        }
        b.add("lemons", KitchenMaterial.glazedFood(lemon)) {
            for (x, y, z) in [(Float(4.4), Float(7.6), Float(0)), (5.7, 7.6, 0.8), (5, 8.7, 0.4), (4.6, 7.6, 1.7)] {
                $0.sphere(radius: 0.85, segments: 14, rings: 10, place: Place(at: [x, y, z], scale: [1.25, 1, 1]))
            }
        }
        return b.entity(name: "lemonadeStand", shadows: true)
    }

    /// The farm stand: the stall in green stripes, heaped with what the garden grew.
    static func farmStand() -> Entity {
        var b = stall(GardenScenery.Paint.leaf)
        GardenScenery.pumpkin(at: [-4.2, 6.85, 0.6], size: 2, to: &b)
        b.add("tomatoes", KitchenMaterial.glazedFood(KitchenPalette.tomato)) {
            for (x, y, z) in [(Float(-0.4), Float(7.7), Float(0)), (1.2, 7.7, 0.4), (0.4, 7.7, 1.6), (0.4, 8.9, 0.7)] { $0.sphere(radius: 0.9, segments: 14, rings: 10, place: Place(at: [x, y, z])) }
        }
        for k in 0..<4 {
            let x = 3.2 + Float(k) * 0.95
            b.add("carrots", KitchenMaterial.glazedFood(GardenScenery.Paint.carrot)) {
                $0.cone(radius: 0.6, height: 3.6, segments: 12, place: Place(at: [x, 7.5, 1.8], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
            b.add("tops", KitchenMaterial.matteFood(GardenScenery.Paint.leaf)) { $0.sphere(radius: 0.6, segments: 10, rings: 6, place: Place(at: [x, 7.7, -0.6], scale: [0.7, 0.7, 1.7])) }
        }
        return b.entity(name: "farmStand", shadows: true)
    }

    /// An upturned flowerpot big enough for a golden spoon to hide under.
    static func flowerpot() -> Entity {
        var b = KitchenBatch()
        b.add("pot", KitchenMaterial.toyPaint(GardenScenery.Paint.pot)) {
            $0.lathe([[5.4, 0], [6.3, 0], [6.4, 0.3], [6.4, 3], [6.1, 3.3], [5.7, 3.3], [4.3, 12.2], [4, 12.6], [1.2, 12.6], [1.1, 11.8], [0, 11.8]], segments: 30)
        }
        b.add("inside", KitchenMaterial.matteFood(GardenScenery.Paint.pot.mixed(with: KitchenPalette.woodDark, amount: 0.55))) { $0.cylinder(radius: 5.6, height: 0.3, segments: 30, place: Place(at: [0, 0.6, 0])) }
        b.add("band", KitchenMaterial.toyPaint(goldColour)) { $0.lathe([[5.36, 5.4], [5.5, 5.5], [5.22, 7.2], [5.06, 7.3]], segments: 30) }
        return b.entity(name: "flowerpot", shadows: true)
    }

    /// The Magpie, with a taste for anything that shines.
    static func magpie() -> Entity {
        var b = KitchenBatch()
        let black = HexColor(0x26262C), blue = HexColor(0x2F5FA8), white = KitchenPalette.chalk
        b.add("black", KitchenMaterial.matteFood(black)) {
            $0.sphere(radius: 3, segments: 24, rings: 16, place: Place(at: [0, 5, -0.4], turn: simd_quatf(angle: -0.35, axis: [1, 0, 0]), scale: [0.95, 1.05, 1.2]))
            $0.sphere(radius: 2.1, segments: 24, rings: 16, place: Place(at: [0, 9, 1.6]))
            // A long tail, held up.
            $0.box([1.9, 0.5, 9], corner: 0.24, place: Place(at: [0, 6.4, -6.8], turn: simd_quatf(angle: 0.42, axis: [1, 0, 0])))
            for x in [Float(-1), 1] { $0.cylinder(radius: 0.24, height: 2.8, segments: 8, place: Place(at: [x * 1.1, 1.2, 0.3])) }
            $0.cone(radius: 0.75, height: 2.8, segments: 12, place: Place(at: [0, 8.7, 4.6], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        b.add("white", KitchenMaterial.matteFood(white)) {
            $0.sphere(radius: 2.5, segments: 22, rings: 14, place: Place(at: [0, 4.4, 0.9], scale: [0.86, 0.92, 0.9]))
            for x in [Float(-1), 1] { $0.sphere(radius: 1.3, segments: 14, rings: 10, place: Place(at: [x * 2.35, 6.2, -0.3], scale: [0.45, 0.8, 1.2])) }
        }
        b.add("blue", KitchenMaterial.glazedFood(blue)) {
            for x in [Float(-1), 1] { $0.sphere(radius: 2.3, segments: 18, rings: 12, place: Place(at: [x * 2.6, 4.7, -1.6], turn: simd_quatf(angle: 0.35, axis: [1, 0, 0]), scale: [0.3, 0.75, 1.45])) }
        }
        b.add("whites", KitchenMaterial.enamel(tint: white)) { for x in [Float(-1), 1] { $0.sphere(radius: 0.55, segments: 14, rings: 10, place: Place(at: [x * 1.05, 9.7, 3.1])) } }
        b.add("eyes", KitchenMaterial.enamel(tint: KitchenPalette.rubber)) { for x in [Float(-1), 1] { $0.sphere(radius: 0.34, segments: 14, rings: 10, place: Place(at: [x * 1.12, 9.75, 3.5])) } }
        // Something shiny in its beak.
        b.add("ring", gold) { $0.torus(major: 1.05, minor: 0.24, segments: 20, sides: 8, place: Place(at: [0, 7.5, 5.7], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))) }
        return b.entity(name: "magpie", shadows: true)
    }

    /// A stall's wooden counter and its awning, striped in `colour` and white.
    private static func stall(_ colour: HexColor) -> KitchenBatch {
        var b = KitchenBatch()
        b.add("wood", KitchenMaterial.wood(.light)) { $0.box([13, 6, 6], corner: 0.5, place: Place(at: [0, 3, 0])) }
        b.add("woodDark", KitchenMaterial.wood(.dark)) {
            $0.box([14.6, 0.9, 7.8], corner: 0.3, place: Place(at: [0, 6.4, 0.4]))
            for x in [Float(-6.5), 6.5] { $0.cylinder(radius: 0.45, height: 9.2, place: Place(at: [x, 11.4, -2.6])) }
            for y in [Float(2.1), 4.1] { $0.box([13.1, 0.16, 6.1], place: Place(at: [0, y, 0])) }
        }
        let tip = simd_quatf(angle: 0.32, axis: [1, 0, 0])
        for k in 0..<8 {
            let stripe = k % 2 == 0 ? colour : KitchenPalette.chalk
            b.add("awning\(k % 2)", KitchenMaterial.matteFood(stripe)) {
                let x = -6.4 + Float(k) * 1.83
                $0.box([1.86, 0.5, 9.2], corner: 0.15, place: Place(at: [x, 15.6, -0.4], turn: tip))
                // The scalloped edge.
                $0.cylinder(radius: 0.93, height: 0.45, segments: 16,
                            place: Place(at: [x, 13.9, 4.0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
        return b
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

    /// The Raccoon, sitting up with a hot dog that isn't its own.
    static func raccoon() -> Entity {
        var b = KitchenBatch()
        let fur = HexColor(0x8C8A88), pale = HexColor(0xE6E0D6), dark = HexColor(0x3B3734)
        b.add("fur", KitchenMaterial.matteFood(fur)) {
            $0.sphere(radius: 3.3, segments: 26, rings: 18, place: Place(at: [0, 3.2, -0.6], scale: [1, 1.05, 1]))
            $0.sphere(radius: 2.7, segments: 26, rings: 18, place: Place(at: [0, 7.3, 0.7], scale: [1.18, 0.92, 1]))
            for x in [Float(-1), 1] {
                $0.sphere(radius: 1.05, segments: 16, rings: 12, place: Place(at: [x * 2.2, 9.7, 0.2], scale: [1, 1.15, 0.5]))
                $0.sphere(radius: 0.85, segments: 14, rings: 10, place: Place(at: [x * 2.0, 4.2, 2.0], scale: [0.9, 1.3, 1.1]))
            }
            // The tail's light rings.
            for k in 0..<3 { $0.sphere(radius: 1.75 - Float(k) * 0.2, segments: 16, rings: 12, place: Place(at: Self.tail(Float(k) * 2))) }
        }
        b.add("dark", KitchenMaterial.matteFood(dark)) {
            // The mask, the hands and feet, and the tail's dark rings.
            for x in [Float(-1), 1] {
                $0.sphere(radius: 1.15, segments: 18, rings: 12, place: Place(at: [x * 1.25, 7.55, 2.55], turn: simd_quatf(angle: x * -0.35, axis: [0, 0, 1]), scale: [1.25, 0.8, 0.62]))
                $0.sphere(radius: 0.62, segments: 14, rings: 10, place: Place(at: [x * 1.6, 3.9, 3.2]))
                $0.sphere(radius: 1.0, segments: 16, rings: 10, place: Place(at: [x * 1.8, 0.55, 1.8], scale: [0.9, 0.55, 1.5]))
                $0.sphere(radius: 0.6, segments: 14, rings: 10, place: Place(at: [x * 2.2, 9.75, 0.6], scale: [1, 1.1, 0.4]))
            }
            for k in 0..<3 { $0.sphere(radius: 1.7 - Float(k) * 0.24, segments: 16, rings: 12, place: Place(at: Self.tail(Float(k) * 2 + 1))) }
            $0.sphere(radius: 0.46, segments: 14, rings: 10, place: Place(at: [0, 6.95, 4.35]))
        }
        b.add("pale", KitchenMaterial.matteFood(pale)) {
            $0.sphere(radius: 1.2, segments: 18, rings: 12, place: Place(at: [0, 6.55, 3.0], scale: [1.05, 0.72, 1.1]))
            $0.sphere(radius: 2.5, segments: 20, rings: 14, place: Place(at: [0, 3, 0.7], scale: [0.85, 1, 0.9]))
            for x in [Float(-1), 1] { $0.sphere(radius: 0.9, segments: 14, rings: 10, place: Place(at: [x * 1.45, 8.6, 2.2], scale: [1.3, 0.42, 0.6])) }
        }
        b.add("whites", KitchenMaterial.enamel(tint: KitchenPalette.chalk)) {
            for x in [Float(-1), 1] { $0.sphere(radius: 0.44, segments: 14, rings: 10, place: Place(at: [x * 1.15, 7.65, 3.15])) }
        }
        b.add("eyes", KitchenMaterial.enamel(tint: KitchenPalette.rubber)) {
            for x in [Float(-1), 1] { $0.sphere(radius: 0.3, segments: 14, rings: 10, place: Place(at: [x * 1.1, 7.65, 3.45])) }
        }
        b.add("bun", KitchenMaterial.matteFood(CookoutScenery.Paint.bun)) {
            for y in [Float(-0.45), 0.45] { $0.sphere(radius: 0.8, segments: 16, rings: 10, place: Place(at: [0, 3.9 + y, 3.7], scale: [2.9, 0.75, 0.9])) }
        }
        b.add("sausage", KitchenMaterial.glazedFood(CookoutScenery.Paint.sausage)) {
            $0.sphere(radius: 0.6, segments: 14, rings: 10, place: Place(at: [0, 3.9, 4.1], scale: [4.7, 0.9, 0.9]))
        }
        return b.entity(name: "raccoon", shadows: true)
    }

    /// Along the Raccoon's tail, ring by ring.
    private static func tail(_ k: Float) -> SIMD3<Float> { [-2.2 - k * 1.05, 1.5 + k * k * 0.16, -3 - sin(k * 0.6) * 0.9] }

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
