#if os(iOS)
import RealityKit
import simd
import AppUI

/// The Cake Climb's cake: ten steps of sponge and icing up to a golden spoon, on a stand in the kitchen, dressed for a party.
@MainActor
enum CakeScenery {
    typealias Place = KitchenGeometry.Place

    /// A step's height, scene units.
    static let rise: Float = 7
    static let steps = Int(CakeClimb.length / CakeClimb.step)
    /// Half the cake's width, and how far a step goes back.
    static let half = Float(CakeClimb.halfWidth * ArenaScene.scale) + 3
    static let depth = Float(CakeClimb.step * ArenaScene.scale)
    static let frontZ = Float(CakeClimb.length / 2 * ArenaScene.scale)

    static let pink = HexColor(0xF3A0B5), cream = HexColor(0xFFF1DA), sponge = HexColor(0xE9BE7C), jam = HexColor(0xC7384C)
    static let sprinkles = [HexColor(0xE8504A), HexColor(0xF6C63C), HexColor(0x4FA9D6), HexColor(0x6BB45C), HexColor(0x9A6BC8)]

    /// How high the cake stands at the host's `y`, a step's edge taken as a little ramp so feet and cherries go over it.
    static func height(at y: Double) -> Double {
        let up = min(max((CakeClimb.length / 2 - y) / CakeClimb.step, 0), Double(steps)), whole = up.rounded(.down)
        let t = min(max((up - whole - 0.84) / 0.16, 0), 1)
        return (whole + t * t * (3 - 2 * t)) * Double(rise)
    }

    static func build() -> Entity {
        let root = Entity()
        root.name = "cake"
        root.addChild(cake())
        root.addChild(trimmings())
        root.addChild(party())
        let spoon = MapProps.goldenSpoon()
        spoon.name = "prize"
        spoon.position = [0, Float(steps) * rise, -frontZ - 28]
        spoon.scale = .init(repeating: 1.35)
        root.addChild(spoon)
        return root
    }

    private static func top(_ k: Int) -> Float { Float(k) * rise }
    private static func front(_ k: Int) -> Float { frontZ - Float(k) * depth }
    private static func icing(_ k: Int) -> HexColor { k % 2 == 0 ? cream : pink }

    private static func cake() -> Entity {
        var b = KitchenBatch()
        for k in 0...steps {
            let back = k == steps ? -frontZ - 62 : front(k + 1) - 3, z0 = front(k) + (k == 0 ? 12 : 0), mid = (z0 + back) / 2, long = z0 - back
            b.add("sponge", KitchenMaterial.matteFood(sponge)) { $0.box([half * 2, top(k) + 8, long], corner: 1, segments: 2, place: Place(at: [0, (top(k) - 9.4) / 2, mid])) }
            // Jam and cream through the middle of each step.
            b.add("jam", KitchenMaterial.glazedFood(jam)) { $0.box([half * 2 + 0.5, 0.9, long + 0.5], corner: 0.3, place: Place(at: [0, top(k) - 4.6, mid])) }
            b.add("filling", KitchenMaterial.matteFood(KitchenPalette.chalk)) { $0.box([half * 2 + 0.7, 0.8, long + 0.7], corner: 0.3, place: Place(at: [0, top(k) - 3.8, mid])) }
            b.add("icing\(k % 2)", KitchenMaterial.glazedFood(icing(k))) {
                $0.box([half * 2 + 1.6, 1.7, long + 0.8], corner: 0.8, segments: 4, place: Place(at: [0, top(k) - 0.85, mid + 0.4]))
                // Runs down the front.
                var x = -half + 2
                var j = k * 3
                while x < half - 1 {
                    let run = 1.4 + Float((j * 7) % 5) * 0.55
                    $0.sphere(radius: 1.25, segments: 12, rings: 8, place: Place(at: [x, top(k) - 1.2 - run / 2, z0 + 0.7], scale: [1, 0.6 + run * 0.55, 0.55]))
                    x += 2.7 + Float((j * 5) % 3) * 0.5
                    j += 1
                }
            }
            for j in 0..<16 where k < steps || j < 10 {
                let x = Float((j * 37 + k * 23) % 48) - 24, z = z0 - 4 - Float((j * 19 + k * 11) % 24)
                b.add("sprinkle\((j + k) % 5)", KitchenMaterial.glazedFood(sprinkles[(j + k) % 5])) {
                    $0.cylinder(radius: 0.28, height: 1.5, segments: 7, place: Place(at: [x, top(k) + 0.2, z],
                        turn: simd_quatf(angle: Float(j) * 1.9, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
                }
            }
        }
        return b.entity(name: "cakeSteps", shadows: true)
    }

    /// Piped cream along both sides, a strawberry on each step, and the candles to run round.
    private static func trimmings() -> Entity {
        var b = KitchenBatch()
        for k in 0...steps {
            let count = k == steps ? 7 : 4
            for side in [Float(-1), 1] {
                for j in 0..<count {
                    let at = SIMD3<Float>(side * (half - 1.3), top(k), front(k) - 3.2 - Float(j) * 8)
                    if j == 1, (k + (side > 0 ? 1 : 0)) % 2 == 0 {
                        strawberry(at: at, size: 1.9, to: &b)
                    } else {
                        dollop(at: at, size: 1.9, to: &b)
                    }
                }
            }
        }
        for j in 0..<7 { dollop(at: [Float(j - 3) * 7.6, top(steps), -frontZ - 56], size: 2.9, to: &b) }
        for x in [Float(-14), 14] { strawberry(at: [x, top(steps), -frontZ - 46], size: 4.6, to: &b) }
        for (k, candle) in CakeClimb.candles.enumerated() {
            let y = Float(height(at: candle.y)), at = SIMD3<Float>(Float(candle.x * ArenaScene.scale), y, Float(candle.y * ArenaScene.scale))
            self.candle(at: at, colour: sprinkles[k % 5], to: &b)
        }
        return b.entity(name: "trimmings", shadows: true)
    }

    private static func dollop(at p: SIMD3<Float>, size r: Float, to b: inout KitchenBatch) {
        b.add("dollop", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.lathe([[0, 0], [r, 0], [r * 1.08, r * 0.35], [r * 0.82, r * 0.75], [r * 0.86, r * 0.95], [r * 0.5, r * 1.4], [r * 0.18, r * 1.85], [0, r * 2.05]], segments: 14, place: Place(at: p))
        }
    }

    private static func strawberry(at p: SIMD3<Float>, size r: Float, to b: inout KitchenBatch) {
        b.add("strawberry", KitchenMaterial.glazedFood(HexColor(0xDC3340))) {
            $0.lathe([[0, 0], [r * 0.95, 0], [r * 1.05, r * 0.45], [r * 0.85, r * 1.15], [r * 0.4, r * 1.85], [0, r * 2.05]], segments: 18, place: Place(at: p))
        }
        b.add("pips", KitchenMaterial.matteFood(KitchenPalette.butter)) {
            for k in 0..<14 {
                let a = Float(k) * 2.4, h = 0.25 + Float(k) / 14 * 1.3, d = r * (h < 0.45 ? 1.04 : 1.12 - (h - 0.45) * 0.52)
                $0.sphere(radius: r * 0.07, segments: 6, rings: 4, place: Place(at: p + [cos(a) * d, h * r, sin(a) * d]))
            }
        }
    }

    private static func candle(at p: SIMD3<Float>, colour: HexColor, to b: inout KitchenBatch) {
        b.add("wax", KitchenMaterial.toyPaint(KitchenPalette.chalk)) { $0.cylinder(radius: 1.9, height: 13, segments: 18, place: Place(at: p + [0, 6.5, 0])) }
        b.add("stripe-\(colour.rgb)", KitchenMaterial.toyPaint(colour)) {
            var twist: [SIMD3<Float>] = []
            for k in 0...44 {
                let t = Float(k) / 44, a = t * 4 * 2 * .pi
                twist.append(p + [cos(a) * 1.75, 0.5 + t * 12, sin(a) * 1.75])
            }
            $0.tube(twist, radius: 0.5, sides: 6, reference: [0, 1, 0])
        }
        b.add("flame", KitchenMaterial.unlit(HexColor(0xFFC04A))) {
            $0.lathe([[0, 0], [0.8, 0.5], [1.05, 1.3], [0.7, 2.6], [0, 4]], segments: 12, place: Place(at: p + [0, 13.6, 0]))
        }
        b.add("cream", KitchenMaterial.matteFood(KitchenPalette.chalk)) { $0.sphere(radius: 3, segments: 16, rings: 8, place: Place(at: p, scale: [1, 0.35, 1])) }
    }

    /// The stand, balloons on strings and presents: the party the cake is for.
    private static func party() -> Entity {
        var b = KitchenBatch()
        b.add("stand", KitchenMaterial.ceramic()) { $0.box([half * 2 + 26, 3, frontZ * 2 + 100], corner: 1.4, segments: 4, place: Place(at: [0, -10.5, -24])) }
        b.add("standEdge", KitchenMaterial.enamel(tint: KitchenPalette.glazes[1])) { $0.box([half * 2 + 27, 1, frontZ * 2 + 101], corner: 0.5, place: Place(at: [0, -10.2, -24])) }
        for k in 0..<16 {
            let side: Float = k % 2 == 0 ? -1 : 1, z = 120 - Float(k / 2) * 46, x = side * (half + 17 + Float((k * 7) % 4) * 4)
            let y = 26 + max(0, (frontZ - z) / depth) * rise + Float((k * 5) % 4) * 7, colour = sprinkles[k % 5]
            b.add("balloon-\(colour.rgb)", KitchenMaterial.enamel(tint: colour)) {
                $0.sphere(radius: 8, segments: 22, rings: 16, place: Place(at: [x, y, z], scale: [0.92, 1.12, 0.92]))
                $0.cone(radius: 1.2, height: 1.8, segments: 10, place: Place(at: [x, y - 10, z]))
            }
            b.add("strings", KitchenMaterial.matteFood(KitchenPalette.chalk)) { $0.tube([[x, y - 10, z], [x + side, y / 2 - 8, z + 2], [x, -9, z]], radius: 0.18, sides: 6, reference: [1, 0, 0]) }
        }
        for (k, spot) in [SIMD2<Float>(-52, 150), [53, 128], [-55, 84]].enumerated() {
            let size = 15 + Float(k) * 2, paper = sprinkles[(k * 2 + 1) % 5], ribbon = sprinkles[(k * 2 + 3) % 5]
            b.add("present-\(paper.rgb)", KitchenMaterial.toyPaint(paper)) { $0.box([size, size * 0.8, size], corner: 0.5, place: Place(at: [spot.x, -12 + size * 0.4, spot.y])) }
            b.add("ribbon-\(ribbon.rgb)", KitchenMaterial.enamel(tint: ribbon)) {
                $0.box([size + 0.3, size * 0.8 + 0.3, 2.4], corner: 0.2, place: Place(at: [spot.x, -12 + size * 0.4, spot.y]))
                $0.box([2.4, size * 0.8 + 0.3, size + 0.3], corner: 0.2, place: Place(at: [spot.x, -12 + size * 0.4, spot.y]))
                for x in [Float(-1), 1] { $0.sphere(radius: 2.4, segments: 14, rings: 10, place: Place(at: [spot.x + x * 2.3, -11 + size * 0.8, spot.y], scale: [1.1, 0.65, 0.6])) }
            }
        }
        return b.entity(name: "party", shadows: true)
    }
}
#endif
