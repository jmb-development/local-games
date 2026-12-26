#if os(iOS)
import RealityKit
import simd
import AppUI

/// The counter map's kitchen: a sink with a running-water trick, the wooden spoon across it, the chopping board and
/// gingham cloth the front spaces stand on, the shelf with the Mouse's hole, the toaster that throws you up there and the tea
/// towel you slide down. Real things at a size that makes the players miniature.
@MainActor
enum CounterScenery {
    typealias Place = KitchenGeometry.Place

    /// The sink's opening (x, z), and how far down its water stands when it is calm.
    static let sinkMin: SIMD2<Float> = [-20.5, -26.5], sinkMax: SIMD2<Float> = [20.5, 8.5]
    static let calmWater: Float = -3
    /// Over the top of the spoon bridge.
    static let floodWater: Float = 3.4
    /// The wall behind the counter.
    static let wallZ: Float = -78
    private static let shelf = Float(BoardMap.shelfTop)

    static func build() -> Entity {
        let root = Entity()
        root.name = "counterScenery"
        root.addChild(room())
        root.addChild(worktop())
        root.addChild(sink())
        root.addChild(water())
        root.addChild(stream())
        root.addChild(front())
        root.addChild(shelfAndSlide())
        root.addChild(dressing())
        return root
    }

    /// The tiled wall, cupboards and window. The counter's own worktop has a sink cut in it, so the room brings none.
    private static func room() -> Entity {
        let gap = KitchenRoomPlan.wallGap(requested: nil, halfExtent: [60, 32], unit: 1)
        let room = KitchenRoom.build(around: [60, 32], unit: 1, enclosure: .back, counter: .none, props: false, haze: false)
        room.position.z = wallZ + 32 + gap
        return room
    }

    private static func worktop() -> Entity {
        let root = Entity()
        root.name = "worktop"
        let a = sinkMin, b = sinkMax, far: Float = 320
        let pieces: [(SIMD2<Float>, SIMD2<Float>)] = [
            ([-far, wallZ], [far, a.y]), ([-far, b.y], [far, 180]), ([-far, a.y], [a.x, b.y]), ([b.x, a.y], [far, b.y]),
        ]
        for (low, high) in pieces {
            root.addChild(KitchenProps.model(KitchenMeshes.floorQuad(min: low, max: high, uvSize: 60),
                                             KitchenMaterial.wood(.light, grain: true), name: "top"))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    private static func sink() -> Entity {
        var b = KitchenBatch()
        let lo = sinkMin, hi = sinkMax, mid = (lo + hi) / 2, size = hi - lo
        let deep: Float = 15
        b.add("basin", KitchenMaterial.steelBrushed) {
            $0.box([size.x, 1, size.y], place: Place(at: [mid.x, -deep, mid.y]))
            for (x, z, w, d) in [(lo.x, mid.y, Float(0.8), size.y), (hi.x, mid.y, 0.8, size.y),
                                 (mid.x, lo.y, size.x, 0.8), (mid.x, hi.y, size.x, 0.8)] {
                $0.box([w, deep, d], place: Place(at: [x, -deep / 2, z]))
            }
        }
        b.add("rim", KitchenMaterial.steel) {
            for (x, z, w, d) in [(lo.x - 0.9, mid.y, Float(3.2), size.y + 5), (hi.x + 0.9, mid.y, 3.2, size.y + 5),
                                 (mid.x, lo.y - 0.9, size.x - 1.4, 3.2), (mid.x, hi.y + 0.9, size.x - 1.4, 3.2)] {
                $0.box([w, 0.7, d], corner: 0.32, place: Place(at: [x, 0.25, z]))
            }
            // The tap: a foot, a swan neck over the sink and a lever.
            $0.lathe([[0, 0], [3.8, 0], [4, 0.4], [3.6, 1.5], [2.4, 2.2], [0, 2.4]], segments: 28, place: Place(at: [0, 0, -31.5]))
            var neck: [SIMD3<Float>] = [[0, 1.5, -31.5], [0, 8, -31.5], [0, 15, -31.5]]
            for k in 1...10 {
                let t = Float(k) / 10 * .pi
                neck.append([0, 15 + sin(t) * 7, -25.5 - cos(t) * 6])
            }
            neck.append([0, 13, -19.5])
            $0.tube(neck, radius: 1.75, sides: 18)
            $0.cylinder(radius: 2.05, height: 1.6, segments: 20, place: Place(at: [0, 12.6, -19.5]))
            $0.tube([[2, 3.4, -31.5], [6, 4.2, -31.5], [10, 5.2, -31.5]], radius: 0.85, sides: 12, reference: [0, 1, 0])
            $0.sphere(radius: 1.05, place: Place(at: [10, 5.2, -31.5]))
        }
        return b.entity(name: "sink", shadows: true)
    }

    /// The water and its suds, all one entity so the flood only has to raise it.
    private static func water() -> Entity {
        let root = Entity()
        root.name = "water"
        root.position.y = calmWater
        let blue = HexColor(0x4FA9D6)
        // A block and not a sheet, so it swells over the rim with sides to it.
        let mid = (sinkMin + sinkMax) / 2, size = sinkMax - sinkMin - 0.8
        let block = KitchenProps.model(.generateBox(width: size.x, height: 12, depth: size.y, cornerRadius: 1.4),
                                       KitchenMaterial.enamel(tint: blue), name: "surface")
        block.position = [mid.x, -6, mid.y]
        root.addChild(block)
        var b = KitchenBatch()
        b.add("suds", KitchenMaterial.ceramic(tint: KitchenPalette.chalk)) {
            var angle: Float = 0.7
            for k in 0..<22 {
                angle += 2.4
                let reach = (Float(k) / 22).squareRoot()
                $0.sphere(radius: 0.8 + Float((k * 5) % 7) * 0.2, segments: 14, rings: 8,
                          place: Place(at: [cos(angle) * reach * 18, 0, -9 + sin(angle) * reach * 15], scale: [1, 0.6, 1]))
            }
        }
        root.addChild(b.entity(name: "suds"))
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Water running from the tap, only there while the trick is on.
    private static func stream() -> Entity {
        var b = KitchenBatch()
        b.add("stream", KitchenMaterial.glazedFood(HexColor(0x9ED4EE))) {
            $0.cylinder(radius: 1.1, height: 16, segments: 16, place: Place(at: [0, -8, 0]))
        }
        let e = b.entity(name: "stream")
        e.position = [0, 12.4, -19.5]
        e.isEnabled = false
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// The gingham cloth, the chopping board and the wooden spoon: what the front spaces and the short cut stand on.
    private static func front() -> Entity {
        let root = Entity()
        root.name = "front"
        let cloth = KitchenProps.model(KitchenMeshes.floorQuad(min: [-41, 41], max: [35, 65], y: 0.16, uvSize: 6.4),
                                       KitchenMaterial.gingham(repeats: 1), name: "cloth")
        root.addChild(cloth)
        var hem = KitchenBatch()
        hem.add("hem", KitchenMaterial.linen()) {
            for (x, z, w, d) in [(Float(-3), Float(40.8), Float(77.4), Float(0.8)), (-3, 65.2, 77.4, 0.8), (-41.2, 53, 0.8, 25), (35.2, 53, 0.8, 25)] {
                $0.box([w, 0.3, d], corner: 0.12, place: Place(at: [x, 0.13, z]))
            }
        }
        root.addChild(hem.entity(name: "hem"))
        KitchenProps.castsShadows(root, false)

        var b = KitchenBatch()
        let pale = HexColor(0xDDB685)
        b.add("board", KitchenMaterial.toyPaint(pale)) { $0.box([50, 2.3, 15.5], corner: 0.9, segments: 5, place: Place(at: [0, 1.15, 26.5])) }
        b.add("boardLines", KitchenMaterial.matteFood(pale.mixed(with: KitchenPalette.woodDark, amount: 0.28))) {
            for (k, z) in [Float(-5.6), -3.1, -0.4, 2.2, 5.1].enumerated() {
                $0.box([46 - Float(k % 3) * 3, 0.05, 0.16], place: Place(at: [Float(k % 2) * 1.5, 2.32, 26.5 + z]))
            }
        }
        // The spoon: a flat handle wide enough to stand on, its bowl resting on the far rim.
        let spoon = HexColor(0xCF9E63)
        b.add("spoon", KitchenMaterial.toyPaint(spoon)) {
            let slope = simd_quatf(angle: 0.052, axis: [0, 1, 0])
            $0.box([49, 1.5, 5.2], corner: 0.7, segments: 5, place: Place(at: [1.5, 1.45, -7.4], turn: slope))
            $0.sphere(radius: 4.6, segments: 32, rings: 18, place: Place(at: [-25.8, 1.7, -9], turn: slope, scale: [1.35, 0.34, 1]))
        }
        b.add("spoonHollow", KitchenMaterial.toyPaint(spoon.mixed(with: KitchenPalette.woodDark, amount: 0.35))) {
            $0.sphere(radius: 3.6, segments: 28, rings: 14, place: Place(at: [-25.9, 2.75, -9], scale: [1.35, 0.16, 1]))
        }
        root.addChild(b.entity(name: "wood", shadows: true))
        return root
    }

    private static func shelfAndSlide() -> Entity {
        var b = KitchenBatch()
        b.add("shelf", KitchenMaterial.wood(.light)) { $0.box([94, 2.4, 17], corner: 0.6, segments: 4, place: Place(at: [0, shelf - 1.2, wallZ + 9])) }
        b.add("brackets", KitchenMaterial.wood(.dark)) {
            for x in [Float(-38), 0, 38] { $0.box([2, 8, 8], corner: 0.4, place: Place(at: [x, shelf - 6.2, wallZ + 4.2])) }
        }
        // The Mouse's hole in the wall, a round-topped doorway.
        var hole: [SIMD2<Float>] = [[5.2, 0], [5.2, 5]]
        for k in 1...11 {
            let a = Float(k) / 12 * .pi
            hole.append([cos(a) * 5.2, 5 + sin(a) * 5.2])
        }
        hole += [[-5.2, 5], [-5.2, 0]]
        let upright = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        let at = SIMD3<Float>(-38, shelf, wallZ + 0.1)
        b.add("holeFrame", KitchenMaterial.wood(.dark)) {
            $0.plate(hole.map { [$0.x * 1.16, -$0.y * 1.09] }, height: 0.3, place: Place(at: at, turn: upright.inverse))
        }
        b.add("hole", KitchenMaterial.unlit(HexColor(0x2A1D16))) {
            $0.plate(hole.map { [$0.x, -$0.y] }, height: 0.5, place: Place(at: at, turn: upright.inverse))
        }
        // The towel, hung over the shelf's edge and down to the counter.
        b.add("towel", KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 1)) {
            var path: [SIMD3<Float>] = [[-29, shelf + 0.35, wallZ + 9], [-29, shelf + 0.35, wallZ + 14]]
            for k in 0...14 {
                let t = Float(k) / 14, ease = t * t * (3 - 2 * t)
                path.append([-29 + t * 3, shelf + 0.2 - ease * (shelf - 0.6), wallZ + 17 + t * 20])
            }
            path.append([-25.6, 0.4, wallZ + 40])
            $0.ribbon(path, across: [1, 0, 0], width: 8, thickness: 0.5, uvSize: 4)
        }
        return b.entity(name: "shelf", shadows: true)
    }

    /// Everyday things round the edges, the toaster (which works for its living) among them.
    private static func dressing() -> Entity {
        let root = Entity()
        root.name = "dressing"
        func stand(_ e: Entity, _ at: SIMD3<Float>, turn: Float = 0) {
            e.position = at
            e.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
            KitchenProps.castsShadows(e, true)
            root.addChild(e)
        }
        stand(KitchenProps.toaster(unit: 1.05, tint: HexColor(0xE8D7B8)), [44, 0, -51], turn: -0.18)
        var toast = KitchenBatch()
        for (z, colour, size) in [(Float(-3.6), KitchenPalette.crust, Float(13)), (3.6, KitchenPalette.crust, 13)] {
            toast.add("crust", KitchenMaterial.matteFood(colour)) { $0.box([size, 12, 1.9], corner: 0.9, segments: 4, place: Place(at: [0, 20, z])) }
            toast.add("crumb", KitchenMaterial.matteFood(HexColor(0xEBC98F))) { $0.box([size - 1.8, 10.4, 2.05], corner: 0.8, segments: 4, place: Place(at: [0, 20, z])) }
        }
        stand(toast.entity(name: "toast"), [44, 0, -51], turn: -0.18)
        stand(KitchenProps.kettle(unit: 1.35, tint: KitchenPalette.glazes[1]), [-55, 0, -50], turn: -0.5)
        stand(KitchenProps.plateStack(unit: 0.92, count: 3), [-47, 0, 3])
        stand(KitchenProps.mug(unit: 1.35, tint: KitchenPalette.glazes[3]), [-60, 0, 26], turn: 2.6)
        stand(KitchenProps.cherryTomato(unit: 3.6), [45, 0, -15])
        stand(KitchenProps.cherryTomato(unit: 3.1), [50, 0, -24], turn: 1)
        stand(KitchenProps.pottedHerb(unit: 1.1), [70, 0, -36])
        stand(KitchenProps.canister(unit: 1.2, tint: KitchenPalette.glazes[2]), [-78, 0, -56])
        return root
    }
}
#endif
