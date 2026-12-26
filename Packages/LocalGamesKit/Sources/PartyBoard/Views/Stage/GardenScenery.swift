#if os(iOS)
import RealityKit
import simd
import AppUI

/// The garden map: vegetable beds on a lawn behind a picket fence, a plank through the carrots with a hose at the end of
/// it, a tree stump to be bounced up on and a gutter to slide down.
@MainActor
enum GardenScenery {
    typealias Place = KitchenGeometry.Place

    enum Paint {
        static let lawn = HexColor(0x7DB553), lawnDark = HexColor(0x659A43), soil = HexColor(0x7A5237), stone = HexColor(0xCFC7B8)
        static let leaf = HexColor(0x4E9A3F), lettuce = HexColor(0x9CCB58), carrot = HexColor(0xF08A2C), pumpkin = HexColor(0xE9812B)
        static let bark = HexColor(0x7B5A41), rings = HexColor(0xE3BE8C), pot = HexColor(0xC9683F), hose = HexColor(0x2E9E5B)
        static let water = HexColor(0x9ED4EE), zinc = HexColor(0xA9B7BE), petals = [HexColor(0xF6C63C), HexColor(0xE86A8A), HexColor(0xF2F0E8), HexColor(0x9A6BC8)]
    }

    /// Lays a ring down.
    private static let flat = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
    private static let stumpTop = Float(BoardMap.stumpTop)
    static let stump: SIMD2<Float> = [-33, -54]
    /// Where the hose lies, its nozzle pointing down the plank.
    static let nozzle: SIMD3<Float> = [-29.5, 3.4, 12.5]

    static func build(_ map: BoardMap) -> Entity {
        let root = Entity()
        root.name = "gardenScenery"
        root.addChild(ground(map))
        root.addChild(beds())
        root.addChild(stumpAndSlide())
        root.addChild(hose())
        root.addChild(jet())
        root.addChild(edges())
        return root
    }

    private static func ground(_ map: BoardMap) -> Entity {
        var b = KitchenBatch()
        b.add("lawn", KitchenMaterial.matteFood(Paint.lawn)) { $0.box([1800, 2, 1800], place: Place(at: [0, -1.02, 0])) }
        b.add("stripes", KitchenMaterial.matteFood(Paint.lawn.mixed(with: Paint.lawnDark, amount: 0.4))) {
            for k in -6...6 { $0.box([13, 0.04, 330], place: Place(at: [Float(k) * 26, 0, 0])) }
        }
        // A flagstone under every space on the grass.
        b.add("stones", KitchenMaterial.matteFood(Paint.stone)) {
            for space in map.spaces where space.position.y == 0 {
                let p = SIMD3<Float>(space.position), wide = 5.3 + Float((space.id * 7) % 4) * 0.25
                $0.lathe([[0, 0], [wide, 0], [wide, 0.05], [wide - 0.5, 0.3], [0, 0.3]], segments: 9, place: Place(at: p + [0, -0.22, 0], turn: simd_quatf(angle: Float(space.id) * 1.3, axis: [0, 1, 0])))
            }
        }
        b.add("tufts", KitchenMaterial.matteFood(Paint.lawnDark)) {
            for k in 0..<60 {
                let a = Float(k) * 2.4, d = 52 + Float((k * 37) % 80), at = SIMD3<Float>(cos(a) * d, 0, sin(a) * d * 1.2)
                guard abs(at.x) > 52 || abs(at.z) > 76 else { continue }
                for j in 0..<3 { $0.cone(radius: 0.5, height: 2.4 + Float((k + j) % 3), segments: 5, place: Place(at: at + [Float(j) * 0.9, 1.2, Float(j % 2)])) }
            }
        }
        let e = b.entity(name: "ground")
        KitchenProps.castsShadows(e, false)
        return e
    }

    private static func beds() -> Entity {
        var b = KitchenBatch()
        func soil(_ low: SIMD2<Float>, _ high: SIMD2<Float>) {
            let mid = (low + high) / 2, size = high - low
            b.add("soil", KitchenMaterial.matteFood(Paint.soil)) { $0.box([size.x, 1.2, size.y], corner: 0.5, segments: 2, place: Place(at: [mid.x, 0.2, mid.y])) }
            b.add("edging", KitchenMaterial.wood(.light)) {
                for z in [low.y, high.y] { $0.box([size.x + 1.6, 1.8, 1], corner: 0.3, place: Place(at: [mid.x, 0.6, z])) }
                for x in [low.x, high.x] { $0.box([1, 1.8, size.y + 1.6], corner: 0.3, place: Place(at: [x, 0.6, mid.y])) }
            }
        }
        // The carrots, and the plank across them.
        soil([-25, 9.2], [25, 25.6])
        for k in 0..<15 {
            for z in [Float(10.9), 24] {
                let x = -23 + Float(k) * 3.3 + (z > 20 ? 1.2 : 0)
                b.add("carrot", KitchenMaterial.glazedFood(Paint.carrot)) { $0.sphere(radius: 1.05, segments: 12, rings: 8, place: Place(at: [x, 1.1, z], scale: [1, 0.75, 1])) }
                fronds(at: [x, 1.6, z], tall: 3.6 + Float((k * 5) % 3) * 0.6, to: &b)
            }
        }
        b.add("plank", KitchenMaterial.toyPaint(HexColor(0xD9A66B))) { $0.box([50, 1.4, 11], corner: 0.4, segments: 2, place: Place(at: [0, 0.7, 18])) }
        b.add("plankLines", KitchenMaterial.matteFood(HexColor(0xB9854E))) {
            for (k, z) in [Float(14.6), 16.9, 19.3, 21.6].enumerated() { $0.box([44 - Float(k % 2) * 8, 0.05, 0.2], place: Place(at: [Float(k % 3) * 2 - 2, 1.41, z])) }
        }
        // Lettuces beside their path, and tomatoes and a pumpkin across from them.
        soil([-26, -14], [-9, 5])
        for i in 0..<3 { for j in 0..<4 { lettuce(at: [-22.6 + Float(i) * 5.4, 0.8, -11.4 + Float(j) * 4.7], size: 2.3 + Float((i + j) % 2) * 0.3, to: &b) } }
        soil([15, -2.5], [26, 7])
        for k in 0..<3 { tomatoPlant(at: [17.4 + Float(k) * 3.4, 0.8, 4.6 - Float(k % 2) * 3.6], to: &b) }
        pumpkin(at: [23, 0.8, 1], size: 2.8, to: &b)
        return b.entity(name: "beds", shadows: true)
    }

    private static func fronds(at p: SIMD3<Float>, tall: Float, to b: inout KitchenBatch) {
        b.add("fronds", KitchenMaterial.matteFood(Paint.leaf)) {
            for k in 0..<5 {
                let a = Float(k) * 1.256 + p.x, out = SIMD3<Float>(cos(a), 0, sin(a))
                let bend: SIMD3<Float> = p + out * 0.5 + SIMD3<Float>(0, tall * 0.6, 0)
                let tip: SIMD3<Float> = p + out * 1.7 + SIMD3<Float>(0, tall, 0)
                $0.tube([p, bend, tip], radius: 0.24, sides: 5, reference: [0.3, 0, 1])
            }
        }
    }

    private static func lettuce(at p: SIMD3<Float>, size r: Float, to b: inout KitchenBatch) {
        b.add("lettuce", KitchenMaterial.matteFood(Paint.lettuce)) {
            $0.sphere(radius: r * 0.62, segments: 12, rings: 8, place: Place(at: p + [0, r * 0.55, 0]))
            for k in 0..<7 {
                let a = Float(k) * 0.9
                $0.sphere(radius: r * 0.62, segments: 10, rings: 7, place: Place(at: p + [cos(a) * r * 0.62, r * 0.34, sin(a) * r * 0.62],
                                                                                 turn: simd_quatf(angle: -a, axis: [0, 1, 0]) * simd_quatf(angle: -0.7, axis: [0, 0, 1]), scale: [0.36, 1, 0.95]))
            }
        }
        b.add("lettuceDark", KitchenMaterial.matteFood(Paint.leaf.mixed(with: Paint.lettuce, amount: 0.5))) {
            for k in 0..<6 {
                let a = Float(k) * 1.05 + 0.4
                $0.sphere(radius: r * 0.6, segments: 10, rings: 7, place: Place(at: p + [cos(a) * r * 0.95, r * 0.2, sin(a) * r * 0.95],
                                                                                turn: simd_quatf(angle: -a, axis: [0, 1, 0]) * simd_quatf(angle: -1.1, axis: [0, 0, 1]), scale: [0.25, 1, 1]))
            }
        }
    }

    private static func tomatoPlant(at p: SIMD3<Float>, to b: inout KitchenBatch) {
        b.add("cane", KitchenMaterial.wood(.light)) { $0.cylinder(radius: 0.22, height: 11, segments: 8, place: Place(at: p + [0, 5.5, 0])) }
        b.add("bush", KitchenMaterial.matteFood(Paint.leaf)) {
            for k in 0..<5 {
                let a = Float(k) * 2.4
                $0.sphere(radius: 1.5 - Float(k) * 0.12, segments: 10, rings: 7, place: Place(at: p + [cos(a) * 0.8, 1.6 + Float(k) * 1.9, sin(a) * 0.8], scale: [1.1, 0.8, 1.1]))
            }
        }
        b.add("tomato", KitchenMaterial.glazedFood(KitchenPalette.tomato)) {
            for k in 0..<5 {
                let a = Float(k) * 2.1 + 0.6
                let off = SIMD3<Float>(cos(a) * 1.8, 2 + Float(k) * 1.6, sin(a) * 1.8)
                $0.sphere(radius: 0.8, segments: 12, rings: 8, place: Place(at: p + off))
            }
        }
    }

    static func pumpkin(at p: SIMD3<Float>, size r: Float, to b: inout KitchenBatch) {
        b.add("pumpkin", KitchenMaterial.glazedFood(Paint.pumpkin)) {
            for k in 0..<8 {
                let a = Float(k) / 8 * 2 * .pi
                $0.sphere(radius: r * 0.62, segments: 14, rings: 10, place: Place(at: p + [cos(a) * r * 0.55, r * 0.72, sin(a) * r * 0.55], scale: [0.9, 1.18, 0.9]))
            }
        }
        b.add("fronds", KitchenMaterial.matteFood(Paint.leaf)) { $0.tube([p + [0, r * 1.3, 0], p + [0.1, r * 1.65, 0], p + [r * 0.3, r * 1.9, 0]], radius: r * 0.12, sides: 8, reference: [0, 0, 1]) }
    }

    // MARK: The stump

    private static func stumpAndSlide() -> Entity {
        var b = KitchenBatch()
        let at = SIMD3<Float>(stump.x, 0, stump.y), r: Float = 19.5
        b.add("bark", KitchenMaterial.matteFood(Paint.bark)) {
            $0.lathe([[0, 0], [r + 4, 0], [r + 1.6, 3], [r + 0.4, 9], [r, stumpTop - 0.8], [r - 0.6, stumpTop], [0, stumpTop - 0.02]], segments: 40, place: Place(at: at))
            // Ridges, and roots spreading at its foot.
            for k in 0..<26 {
                let a = Float(k) / 26 * 2 * .pi
                $0.box([1.5, stumpTop - 1.4, 1.6], corner: 0.6, segments: 2, place: Place(at: at + [cos(a) * (r + 0.4), stumpTop / 2 - 0.4, sin(a) * (r + 0.4)], turn: simd_quatf(angle: -a, axis: [0, 1, 0])))
            }
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi + 0.5, out = SIMD3<Float>(cos(a), 0, sin(a))
                let near: SIMD3<Float> = at + out * (r - 1) + SIMD3<Float>(0, 4.5, 0)
                let bend: SIMD3<Float> = at + out * (r + 4) + SIMD3<Float>(0, 1.4, 0)
                let tip: SIMD3<Float> = at + out * (r + 8) + SIMD3<Float>(0, 0.1, 0)
                $0.tube([near, bend, tip], radius: 1.7, sides: 10, reference: [0, 1, 0])
            }
        }
        b.add("rings", KitchenMaterial.matteFood(Paint.rings)) { $0.cylinder(radius: r - 1, height: 0.4, segments: 40, place: Place(at: at + [0, stumpTop - 0.18, 0])) }
        b.add("ringLines", KitchenMaterial.matteFood(Paint.rings.mixed(with: Paint.bark, amount: 0.4))) {
            for k in 1..<6 { $0.torus(major: Float(k) * 3.1, minor: 0.14, segments: 40, sides: 6, place: Place(at: at + [Float(k % 2) * 0.4, stumpTop + 0.02, 0], turn: flat)) }
        }
        // The Magpie's nest in the middle.
        b.add("nest", KitchenMaterial.matteFood(HexColor(0x8D6A42))) {
            for k in 0..<3 { $0.torus(major: 4.1 - Float(k) * 0.2, minor: 0.7, segments: 22, sides: 7, place: Place(at: at + [0, stumpTop + 0.5 + Float(k) * 0.75, 0], turn: flat)) }
        }
        // The gutter down to the grass.
        var path: [SIMD3<Float>] = [[-43.4, stumpTop + 0.4, -44], [-43, stumpTop + 0.3, -36]]
        for k in 0...14 {
            let t = Float(k) / 14, ease = t * t * (3 - 2 * t)
            path.append([-43 + t * 6, stumpTop + 0.2 - ease * (stumpTop - 0.4), -35 + t * 15])
        }
        path.append([-36.6, 0.4, -17.5])
        b.add("gutter", KitchenMaterial.toyPaint(Paint.zinc)) {
            $0.ribbon(path, across: [1, 0, 0], width: 7.4, thickness: 0.5, uvSize: 4)
            for side in [Float(-1), 1] { $0.tube(path.map { $0 + [side * 3.8, 0.7, 0] }, radius: 0.75, sides: 8, reference: [1, 0, 0]) }
        }
        // The mushroom that bounces you up.
        let m = SIMD3<Float>(4, 0, -59)
        b.add("stalk", KitchenMaterial.matteFood(KitchenPalette.linen)) { $0.lathe([[0, 0], [3, 0], [2.3, 2], [2.1, 5.4], [0, 5.4]], segments: 20, place: Place(at: m)) }
        b.add("cap", KitchenMaterial.glazedFood(HexColor(0xD8412F))) { $0.lathe([[0, 4.6], [6.4, 4.4], [6.8, 5.2], [6, 7.4], [3.6, 9.2], [0, 9.9]], segments: 32, place: Place(at: m)) }
        b.add("spots", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for (a, d, h, s) in [(Float(0.4), Float(3.2), Float(9.1), Float(1.1)), (2.2, 4.4, 8.4, 0.9), (3.9, 3.6, 8.95, 1.2), (5.3, 5.3, 7.7, 0.8), (1.3, 5.6, 7.3, 0.9), (4.7, 0.6, 9.7, 0.9)] {
                $0.sphere(radius: s, segments: 12, rings: 7, place: Place(at: m + [cos(a) * d, h, sin(a) * d], scale: [1, 0.35, 1]))
            }
        }
        return b.entity(name: "stump", shadows: true)
    }

    // MARK: The hose

    /// The hose and its tap: "hose" is the end that shakes.
    private static func hose() -> Entity {
        let root = Entity()
        root.name = "hoseAndTap"
        var b = KitchenBatch()
        b.add("hose", KitchenMaterial.toyPaint(Paint.hose)) {
            for k in 0..<3 { $0.torus(major: 5.4 - Float(k) * 0.5, minor: 0.85, segments: 30, sides: 9, place: Place(at: [-49, 0.9 + Float(k) * 1.5, 10], turn: flat)) }
            $0.tube([[-44, 0.9, 12], [-42, 0.9, 17.2], [-37, 0.9, 17], [-33, 1.2, 14]], radius: 0.85, sides: 9, reference: [0, 1, 0])
        }
        b.add("post", KitchenMaterial.wood(.light)) { $0.box([3, 17, 3], corner: 0.5, place: Place(at: [-51, 8.5, 1])) }
        b.add("tap", KitchenMaterial.steel) {
            $0.tube([[-51, 13, 2], [-51, 13, 5.4], [-51, 10.8, 6]], radius: 0.9, sides: 10, reference: [1, 0, 0])
            $0.box([4, 0.8, 0.9], corner: 0.3, place: Place(at: [-51, 14.6, 4]))
        }
        root.addChild(b.entity(name: "coil", shadows: true))
        var end = KitchenBatch()
        end.add("hose", KitchenMaterial.toyPaint(Paint.hose)) { $0.tube([[-3.6, -2.2, 1.5], [-1.8, -0.6, 0.6], [0, 0, 0]], radius: 0.85, sides: 9, reference: [0, 0, 1]) }
        end.add("nozzle", KitchenMaterial.enamel(tint: HexColor(0xF2B632))) {
            $0.lathe([[0, 0], [1.2, 0], [1.35, 1], [0.95, 2.6], [1.5, 3.8], [1.25, 4.1], [0, 4.1]], segments: 18, place: Place(turn: simd_quatf(angle: -.pi / 2, axis: [0, 0, 1])))
        }
        let e = end.entity(name: "nozzle", shadows: true)
        e.position = nozzle
        e.orientation = simd_quatf(angle: -0.12, axis: [0, 1, 0])
        root.addChild(e)
        return root
    }

    /// The water, along +x from the nozzle; only there while the hose is on.
    private static func jet() -> Entity {
        var b = KitchenBatch()
        b.add("jet", KitchenMaterial.glazedFood(Paint.water)) {
            $0.tube([[4, 0, 0], [22, 1.6, 0.6], [42, 0.8, 1], [58, -2.4, 1.4]], radius: 1.9, sides: 12, reference: [0, 0, 1])
            for k in 0..<16 {
                let x = 9 + Float(k) * 3.1, side: Float = k % 2 == 0 ? -1 : 1
                $0.sphere(radius: 0.7 + Float((k * 3) % 4) * 0.28, segments: 10, rings: 7, place: Place(at: [x, Float((k * 5) % 5) - 1.6, side * (2.2 + Float((k * 7) % 4))]))
            }
        }
        b.add("foam", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for k in 0..<12 {
                let a = Float(k) * 2.4
                $0.sphere(radius: 1.5 + Float(k % 3) * 0.5, segments: 10, rings: 7, place: Place(at: [57 + cos(a) * 3.4, -2 + Float(k % 4) * 0.7, 1.4 + sin(a) * 4]))
            }
        }
        let e = b.entity(name: "jet")
        e.position = nozzle + [0, 1, 0]
        e.orientation = simd_quatf(angle: -0.12, axis: [0, 1, 0])
        e.isEnabled = false
        KitchenProps.castsShadows(e, false)
        return e
    }

    // MARK: Round the edges

    private static func edges() -> Entity {
        var b = KitchenBatch()
        // A white picket fence along the back and down the sides, a hedge and trees behind it.
        b.add("fence", KitchenMaterial.toyPaint(KitchenPalette.chalk)) { g in
            func run(_ count: Int, _ at: (Int) -> SIMD3<Float>, turn: simd_quatf, rail: SIMD3<Float>, middle: SIMD3<Float>) {
                for k in 0..<count {
                    let p = at(k)
                    g.box([5.4, 24, 1.4], corner: 0.4, segments: 1, place: Place(at: p + [0, 12, 0], turn: turn))
                    g.cone(radius: 3, height: 4.4, segments: 4, place: Place(at: p + [0, 26, 0], turn: turn * simd_quatf(angle: .pi / 4, axis: [0, 1, 0]), scale: [1, 1, 1]))
                }
                for y in [Float(7), 18] { g.box(rail, corner: 0.3, place: Place(at: middle + [0, y, 0])) }
            }
            run(27, { [-104 + Float($0) * 8, 0, -92] }, turn: simd_quatf(angle: 0, axis: [0, 1, 0]), rail: [216, 2.4, 1.2], middle: [0, 0, -93.2])
            let side = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            for x in [Float(-107), 107] { run(24, { [x, 0, -86 + Float($0) * 8] }, turn: side, rail: [1.2, 2.4, 190], middle: [x + (x < 0 ? -1.2 : 1.2), 0, 6]) }
        }
        b.add("hedge", KitchenMaterial.matteFood(CookoutScenery.Paint.hedge)) {
            for k in 0..<22 { $0.sphere(radius: 17 + Float((k * 5) % 6) * 1.6, segments: 12, rings: 8, place: Place(at: [-190 + Float(k) * 18, 12, -122 - Float(k % 3) * 7], scale: [1.1, 1.15, 0.9])) }
        }
        b.add("trunks", KitchenMaterial.matteFood(Paint.bark)) { for x in [Float(-120), 10, 128] { $0.cylinder(radius: 6, height: 90, segments: 10, place: Place(at: [x, 45, -190])) } }
        b.add("trees", KitchenMaterial.matteFood(Paint.lawnDark)) {
            for (k, x) in [Float(-120), 10, 128].enumerated() {
                for j in 0..<6 {
                    let a = Float(j) * 1.05 + Float(k)
                    $0.sphere(radius: 32, segments: 14, rings: 9, place: Place(at: [x + cos(a) * 26, 104 + sin(a * 1.7) * 14, -190 + sin(a) * 16], scale: [1, 0.85, 1]))
                }
            }
        }
        // Sunflowers along the fence, flowers down the sides.
        for (k, x) in [Float(-88), -74, -62, 12, 30, 44, 58, 72, 86].enumerated() { sunflower(at: [x, 0, -84 + Float(k % 2) * 3], tall: 25 + Float((k * 5) % 4) * 3, to: &b) }
        for k in 0..<34 {
            let side: Float = k % 2 == 0 ? -1 : 1, z = -66 + Float(k / 2) * 8.2, x = side * (60 + Float((k * 7) % 4) * 4.5)
            flower(at: [x, 0, z], tall: 6 + Float((k * 3) % 4) * 1.3, petals: Paint.petals[(k * 3) % 4], to: &b)
        }
        // A watering can, a pumpkin patch and spare pots, the right way up.
        wateringCan(at: [52, 0, -36], turn: 2.6, to: &b)
        pumpkin(at: [-52, 0, -18], size: 5, to: &b)
        pumpkin(at: [-61, 0, -10], size: 3.6, to: &b)
        b.add("spare", KitchenMaterial.toyPaint(Paint.pot)) {
            for (x, z, y) in [(Float(70), Float(24), Float(0)), (79, 30, 0), (70, 24, 5)] {
                $0.lathe([[0, 0], [3.6, 0], [4.8, 8], [5.5, 8], [5.5, 10.4], [4.6, 10.4], [4.3, 8.6], [0, 8.2]], segments: 26, place: Place(at: [x, y, z]))
            }
        }
        let e = b.entity(name: "edges", shadows: true)
        return e
    }

    private static func sunflower(at p: SIMD3<Float>, tall: Float, to b: inout KitchenBatch) {
        let head = p + [0, tall, 1.5], tip = simd_quatf(angle: 1.25, axis: [1, 0, 0])
        b.add("stems", KitchenMaterial.matteFood(Paint.leaf)) {
            $0.tube([p, p + [0.6, tall * 0.5, 0], head], radius: 0.7, sides: 8, reference: [0, 0, 1])
            for (h, side) in [(Float(0.35), Float(1)), (0.6, -1)] { $0.sphere(radius: 3.2, segments: 10, rings: 6, place: Place(at: p + [side * 2.8, tall * h, 0.4], turn: simd_quatf(angle: side * 0.5, axis: [0, 0, 1]), scale: [1, 0.16, 0.6])) }
        }
        b.add("sunPetals", KitchenMaterial.matteFood(Paint.petals[0])) {
            for k in 0..<14 {
                let a = Float(k) / 14 * 2 * .pi
                $0.sphere(radius: 2.4, segments: 8, rings: 5, place: Place(at: head + tip.act([cos(a) * 4.4, 0, sin(a) * 4.4]), turn: tip * simd_quatf(angle: -a, axis: [0, 1, 0]), scale: [1, 0.18, 0.45]))
            }
        }
        b.add("sunFace", KitchenMaterial.matteFood(KitchenPalette.chocolate)) { $0.sphere(radius: 3.4, segments: 18, rings: 9, place: Place(at: head + tip.act([0, 0.4, 0]), turn: tip, scale: [1, 0.3, 1])) }
    }

    private static func flower(at p: SIMD3<Float>, tall: Float, petals: HexColor, to b: inout KitchenBatch) {
        b.add("stems", KitchenMaterial.matteFood(Paint.leaf)) {
            $0.cylinder(radius: 0.3, height: tall, segments: 6, place: Place(at: p + [0, tall / 2, 0]))
            $0.sphere(radius: 1.8, segments: 8, rings: 5, place: Place(at: p + [0.9, tall * 0.35, 0], turn: simd_quatf(angle: 0.7, axis: [0, 0, 1]), scale: [1, 0.2, 0.5]))
        }
        b.add("petals-\(petals.rgb)", KitchenMaterial.matteFood(petals)) {
            for k in 0..<6 {
                let a = Float(k) * 1.047
                $0.sphere(radius: 1.25, segments: 8, rings: 5, place: Place(at: p + [cos(a) * 1.5, tall + 0.2, sin(a) * 1.5], scale: [1, 0.45, 1]))
            }
        }
        b.add("sunCentres", KitchenMaterial.matteFood(KitchenPalette.butter)) { $0.sphere(radius: 0.95, segments: 10, rings: 6, place: Place(at: p + [0, tall + 0.6, 0], scale: [1, 0.6, 1])) }
    }

    private static func wateringCan(at p: SIMD3<Float>, turn: Float, to b: inout KitchenBatch) {
        let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
        func at(_ v: SIMD3<Float>) -> SIMD3<Float> { p + spin.act(v) }
        b.add("can", KitchenMaterial.enamel(tint: HexColor(0x3F8FB8))) {
            $0.lathe([[0, 0], [7, 0], [7.4, 0.6], [6.8, 13], [6, 14], [0, 13.4]], segments: 30, place: Place(at: p))
            $0.tube([at([6.4, 3, 0]), at([12, 8, 0]), at([17, 16, 0])], radius: 1.4, sides: 12, reference: [0, 0, 1])
            $0.sphere(radius: 3, segments: 16, rings: 10, place: Place(at: at([18, 17.6, 0]), turn: spin * simd_quatf(angle: -0.7, axis: [0, 0, 1]), scale: [0.45, 1, 1]))
            $0.tube([at([-6, 12.4, 0]), at([-8, 19, 0]), at([0, 22, 0]), at([5.6, 13.4, 0])], radius: 0.9, sides: 10, reference: [0, 0, 1])
        }
    }
}
#endif
