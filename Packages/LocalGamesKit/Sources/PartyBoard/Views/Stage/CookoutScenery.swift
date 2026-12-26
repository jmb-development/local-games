#if os(iOS)
import RealityKit
import simd
import AppUI

/// The cookout map's yard: a plank picnic table over a lawn, a grill whose lid opens and shuts and whose coals flare, a
/// tray of hot dogs, the cooler the spatula flips you onto and the beach towel you slide down.
@MainActor
enum CookoutScenery {
    typealias Place = KitchenGeometry.Place

    enum Paint {
        static let lawn = HexColor(0x6FA84A), lawnDark = HexColor(0x558C3C), hedge = HexColor(0x4B7F3A)
        static let grill = HexColor(0x2B2826), lid = HexColor(0xB93A2E), coal = HexColor(0x3A3230)
        static let ember = HexColor(0xF07A2E), flame = HexColor(0xFFD04E), flameTip = HexColor(0xF2782A)
        static let cooler = HexColor(0x2F7FC9), tray = HexColor(0xC93B32)
        static let bun = HexColor(0xD9984C), sausage = HexColor(0xB5532F), mustard = HexColor(0xF2BE2E)
        static let melon = HexColor(0xE2504F), rind = HexColor(0x3E8A45), corn = HexColor(0xF5CC4D)
    }

    /// The grill's box (x, z), and the hinge its lid turns on.
    static let grillMin: SIMD2<Float> = [-28, -60], grillMax: SIMD2<Float> = [28, -28]
    private static let grate = Float(BoardMap.grate), coolerTop = Float(BoardMap.coolerTop)
    /// How far back the lid leans when it is up, radians.
    static let lidUp: Float = 1.85
    private static let lawnY: Float = -72

    static func build() -> Entity {
        let root = Entity()
        root.name = "cookoutScenery"
        root.addChild(yard())
        root.addChild(table())
        root.addChild(grill())
        root.addChild(lid())
        root.addChild(embers())
        root.addChild(flames())
        root.addChild(front())
        root.addChild(coolerAndSlide())
        root.addChild(dressing())
        return root
    }

    // MARK: The yard

    private static func yard() -> Entity {
        var b = KitchenBatch()
        b.add("lawn", KitchenMaterial.matteFood(Paint.lawn)) { $0.box([2600, 1, 2600], place: Place(at: [0, lawnY - 0.5, 0])) }
        // Mown stripes.
        b.add("stripes", KitchenMaterial.matteFood(Paint.lawn.mixed(with: Paint.lawnDark, amount: 0.35))) {
            for k in -5...5 { $0.box([42, 0.4, 720], place: Place(at: [Float(k) * 84, lawnY + 0.1, 0])) }
        }
        b.add("tufts", KitchenMaterial.matteFood(Paint.lawnDark)) {
            for k in 0..<70 {
                let a = Float(k) * 2.4, d = 105 + Float((k * 37) % 170)
                for j in 0..<3 {
                    $0.cone(radius: 1.6, height: 9 + Float((k + j) % 4) * 2, segments: 5,
                            place: Place(at: [cos(a) * d + Float(j) * 3, lawnY, sin(a) * d * 0.95 + Float(j % 2) * 3]))
                }
            }
        }
        b.add("daisies", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for k in 0..<26 {
                let a = Float(k) * 2.4 + 0.9, d = 100 + Float((k * 53) % 150)
                $0.sphere(radius: 3, segments: 9, rings: 5, place: Place(at: [cos(a) * d, lawnY + 5, sin(a) * d], scale: [1, 0.4, 1]))
            }
        }
        // The fence round the back and sides, with a hedge along its foot.
        b.add("fence", KitchenMaterial.wood(.light, grain: true)) {
            for k in 0..<44 {
                let x = -473 + Float(k) * 22, tall = 150 + Float((k * 7) % 5) * 3
                $0.box([21.5, tall, 4], corner: 1.2, segments: 1, place: Place(at: [x, lawnY + tall / 2, -330]))
            }
            let turn = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            for side in [Float(-1), 1] {
                for k in 0..<30 {
                    let tall = 150 + Float((k * 7) % 5) * 3
                    $0.box([21.5, tall, 4], corner: 1.2, segments: 1, place: Place(at: [side * 470, lawnY + tall / 2, -320 + Float(k) * 22], turn: turn))
                }
            }
        }
        b.add("hedge", KitchenMaterial.matteFood(Paint.hedge)) {
            for k in 0..<26 {
                let x = -460 + Float(k) * 37, r = 26 + Float((k * 5) % 7) * 2.4
                $0.sphere(radius: r, segments: 12, rings: 8, place: Place(at: [x, lawnY + r * 0.6, -300 + Float(k % 3) * 8], scale: [1.1, 1, 0.8]))
            }
        }
        b.add("hedgeLight", KitchenMaterial.matteFood(Paint.hedge.mixed(with: Paint.lawn, amount: 0.55))) {
            for k in 0..<18 {
                let x = -440 + Float(k) * 52, r = 17 + Float((k * 3) % 5) * 2
                $0.sphere(radius: r, segments: 12, rings: 8, place: Place(at: [x, lawnY + r * 0.6, -272 + Float(k % 2) * 9]))
            }
        }
        // The benches either side of the table.
        b.add("bench", KitchenMaterial.wood(.light, grain: true)) {
            for side in [Float(-1), 1] {
                for k in 0..<2 { $0.box([14, 4, 190], corner: 1, segments: 2, place: Place(at: [side * (104 + Float(k) * 15.5), -32, -4])) }
            }
        }
        let e = b.entity(name: "yard")
        KitchenProps.castsShadows(e, false)
        return e
    }

    private static func table() -> Entity {
        var b = KitchenBatch()
        let warm = KitchenPalette.crust.mixed(with: KitchenPalette.linen, amount: 0.35)
        for k in 0..<8 {
            // Planks across the way you walk, no two quite the same.
            let tone = warm.mixed(with: KitchenPalette.woodDark, amount: [0.0, 0.1, 0.04, 0.14, 0.06, 0.02, 0.12, 0.05][k])
            b.add("plank\(k)", KitchenMaterial.toyPaint(tone)) {
                $0.box([19.2, 4, 178], corner: 0.7, segments: 2, place: Place(at: [-68.6 + Float(k) * 19.6, -2, -5]))
            }
            b.add("grain", KitchenMaterial.matteFood(warm.mixed(with: KitchenPalette.woodDark, amount: 0.3))) {
                for j in 0..<4 {
                    let x = -75.5 + Float(k) * 19.6 + Float(j) * 4.6, z = Float((k * 31 + j * 47) % 90) - 50
                    $0.box([0.28, 0.06, 60 + Float((k + j) % 3) * 16], place: Place(at: [x, 0.01, z]))
                }
            }
            b.add("bolts", KitchenMaterial.steel) {
                for z in [Float(-86), 76] { $0.cylinder(radius: 1.3, height: 0.5, segments: 14, place: Place(at: [-68.6 + Float(k) * 19.6, 0.1, z])) }
            }
        }
        b.add("under", KitchenMaterial.matteFood(KitchenPalette.woodDark)) { $0.box([154, 3, 172], place: Place(at: [0, -6, -5])) }
        return b.entity(name: "table", shadows: false)
    }

    // MARK: The grill

    private static func grill() -> Entity {
        var b = KitchenBatch()
        let lo = grillMin, hi = grillMax, mid = (lo + hi) / 2, size = hi - lo
        b.add("body", KitchenMaterial.enamel(tint: Paint.grill)) {
            $0.box([size.x - 2, 1, size.y - 2], place: Place(at: [mid.x, 0.9, mid.y]))
            for (x, z, w, d) in [(lo.x, mid.y, Float(1.6), size.y), (hi.x, mid.y, 1.6, size.y), (mid.x, lo.y, size.x, 1.6), (mid.x, hi.y, size.x, 1.6)] {
                $0.box([w, 6.6, d], corner: 0.6, place: Place(at: [x, 3.6, z]))
            }
            for x in [lo.x + 3, hi.x - 3] { for z in [lo.y + 3, hi.y - 3] { $0.cylinder(radius: 1.6, height: 1.6, place: Place(at: [x, 0.6, z])) } }
        }
        b.add("trim", KitchenMaterial.steel) {
            for z in [lo.y, hi.y] { $0.box([size.x + 1, 0.6, 2.2], corner: 0.25, place: Place(at: [mid.x, 6.9, z])) }
            for x in [lo.x, hi.x] { $0.box([2.2, 0.6, size.y + 1], corner: 0.25, place: Place(at: [x, 6.9, mid.y])) }
            // Its knobs' plates.
            for x in [Float(-14), 0, 14] {
                $0.cylinder(radius: 1.9, height: 0.6, segments: 20, place: Place(at: [x, 3.6, hi.y + 1], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
        b.add("knobs", KitchenMaterial.toyPaint(Paint.lid)) {
            for x in [Float(-14), 0, 14] {
                $0.cylinder(radius: 1.4, height: 1.6, segments: 20, place: Place(at: [x, 3.6, hi.y + 1.6], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
        b.add("bars", KitchenMaterial.steelBrushed) {
            var x = lo.x + 2.6
            while x < hi.x - 2 {
                $0.box([0.9, 0.7, size.y - 1.6], corner: 0.3, segments: 2, place: Place(at: [x, grate - 0.35, mid.y]))
                x += 2.3
            }
            for z in [mid.y - 9, mid.y + 9] { $0.box([size.x - 2, 0.6, 1], place: Place(at: [mid.x, grate - 0.9, z])) }
        }
        b.add("coals", KitchenMaterial.matteFood(Paint.coal)) {
            for k in 0..<60 {
                let x = lo.x + 3 + Float((k * 17) % 50), z = lo.y + 3 + Float((k * 11) % 27)
                $0.sphere(radius: 2.1 + Float(k % 3) * 0.3, segments: 8, rings: 6, place: Place(at: [x, 2.2, z], scale: [1, 0.7, 1]))
            }
        }
        b.add("warm", KitchenMaterial.unlit(Paint.flameTip.mixed(with: Paint.coal, amount: 0.35))) {
            for k in 0..<26 {
                let x = lo.x + 4 + Float((k * 23) % 48), z = lo.y + 4 + Float((k * 7) % 25)
                $0.sphere(radius: 1.5, segments: 8, rings: 6, place: Place(at: [x, 2.7, z], scale: [1, 0.6, 1]))
            }
        }
        // A corn cob and two burgers that got here first, along the back.
        for (k, x) in [Float(-22), 22].enumerated() { burger(at: [x, grate, -55], cheese: k == 0, to: &b) }
        corn(at: [0, grate + 1.8, -55.5], turn: 0.05, to: &b)
        return b.entity(name: "grill", shadows: true)
    }

    /// The lid, hung on its back edge: child "lid" turns about the hinge, 0 shut and `lidUp` open.
    private static func lid() -> Entity {
        let hinge = Entity()
        hinge.name = "lid"
        hinge.position = [0, 7.2, grillMin.y]
        let depth = grillMax.y - grillMin.y, width = grillMax.x - grillMin.x + 1
        var arc: [SIMD3<Float>] = [], side: [SIMD2<Float>] = []
        for k in 0...18 {
            let a = Float(k) / 18 * .pi
            let z = depth / 2 - cos(a) * depth / 2, y = pow(sin(a), 0.75) * 15
            arc.append([0, y, z])
            side.append([y, z])
        }
        var b = KitchenBatch()
        b.add("shell", KitchenMaterial.enamel(tint: Paint.lid)) {
            $0.ribbon(arc, across: [1, 0, 0], width: width, thickness: 1, uvSize: 10)
            // Its ends: the arc's outline, standing on edge.
            for x in [-width / 2 - 0.4, width / 2 - 0.6] {
                $0.plate(side, height: 1, place: Place(at: [x, 0, 0], turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
            }
        }
        b.add("inside", KitchenMaterial.matteFood(Paint.grill)) {
            $0.ribbon(arc.map { [0, $0.y * 0.95, depth / 2 + ($0.z - depth / 2) * 0.95] }, across: [1, 0, 0], width: width - 1.6, thickness: 0.4, uvSize: 10)
        }
        b.add("handle", KitchenMaterial.wood(.light)) {
            $0.cylinder(radius: 1.2, height: 26, segments: 16, place: Place(at: [0, 8.6, depth + 2.2], turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
        }
        b.add("posts", KitchenMaterial.steel) {
            for x in [Float(-10), 10] { $0.tube([[x, 7.4, depth - 2], [x, 8.6, depth + 2.2]], radius: 0.7, sides: 10, reference: [1, 0, 0]) }
            $0.cylinder(radius: 2.8, height: 0.8, segments: 24, place: Place(at: [0, 14.6, depth * 0.62], turn: simd_quatf(angle: 0.35, axis: [1, 0, 0])))
        }
        b.add("dial", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.cylinder(radius: 2.2, height: 1, segments: 24, place: Place(at: [0, 14.7, depth * 0.62], turn: simd_quatf(angle: 0.35, axis: [1, 0, 0])))
        }
        hinge.addChild(b.entity(name: "lidShell", shadows: true))
        hinge.orientation = simd_quatf(angle: -lidUp, axis: [1, 0, 0])
        return hinge
    }

    /// The bright coals of a grill about to flare.
    private static func embers() -> Entity {
        var b = KitchenBatch()
        b.add("embers", KitchenMaterial.unlit(Paint.ember)) {
            for k in 0..<48 {
                let x = grillMin.x + 3 + Float((k * 29) % 50), z = grillMin.y + 3 + Float((k * 13) % 27)
                $0.sphere(radius: 2.2, segments: 8, rings: 6, place: Place(at: [x, 3.0, z], scale: [1, 0.6, 1]))
            }
        }
        let e = b.entity(name: "embers")
        e.isEnabled = false
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// Flames over the whole grate, standing on y = 0 of their own so they can be stretched.
    private static func flames() -> Entity {
        var b = KitchenBatch()
        for k in 0..<22 {
            let x = grillMin.x + 4 + Float((k * 19) % 48), z = grillMin.y + 4 + Float((k * 9) % 24), tall = 9 + Float((k * 5) % 7) * 1.4
            b.add("outer", KitchenMaterial.unlit(Paint.flameTip)) { flame(at: [x, 0, z], radius: 3, height: tall, to: &$0) }
            b.add("inner", KitchenMaterial.unlit(Paint.flame)) { flame(at: [x, 0, z + 2.2], radius: 2, height: tall * 0.7, to: &$0) }
        }
        let e = b.entity(name: "flames")
        e.position.y = 3
        e.isEnabled = false
        KitchenProps.castsShadows(e, false)
        return e
    }

    private static func flame(at p: SIMD3<Float>, radius r: Float, height h: Float, to g: inout KitchenGeometry) {
        g.lathe([[0, 0], [r * 0.7, h * 0.08], [r, h * 0.25], [r * 0.8, h * 0.5], [r * 0.36, h * 0.8], [0, h]], segments: 10, place: Place(at: p))
    }

    // MARK: On the table

    /// The red check cloth along the front and the tray of hot dogs across the middle.
    private static func front() -> Entity {
        let root = Entity()
        root.name = "front"
        let cloth = KitchenProps.model(KitchenMeshes.floorQuad(min: [-42, 42.5], max: [40, 66.5], y: 0.16, uvSize: 6.4),
                                       KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 1), name: "cloth")
        root.addChild(cloth)
        KitchenProps.castsShadows(root, false)

        var b = KitchenBatch()
        b.add("tray", KitchenMaterial.toyPaint(Paint.tray)) {
            $0.box([52, 1.2, 18], corner: 0.6, segments: 3, place: Place(at: [-1, 0.6, 24]))
            for (x, z, w, d) in [(Float(-1), Float(15.2), Float(53), Float(1.4)), (-1, 32.8, 53, 1.4), (-27, 24, 1.4, 18), (25, 24, 1.4, 18)] {
                $0.box([w, 3, d], corner: 0.6, segments: 3, place: Place(at: [x, 1.5, z]))
            }
        }
        b.add("paper", KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 1)) {
            $0.ribbon([[-1, 1.4, 16.2], [-1, 1.4, 31.8]], across: [1, 0, 0], width: 50, thickness: 0.3, uvSize: 5)
        }
        hotDog(at: [-13, 1.6, 18.6], turn: 0.04, to: &b)
        hotDog(at: [11, 1.6, 18.6], turn: -0.05, to: &b)
        root.addChild(b.entity(name: "tray", shadows: true))
        return root
    }

    private static func hotDog(at p: SIMD3<Float>, turn: Float, to b: inout KitchenBatch) {
        let spin = simd_quatf(angle: turn, axis: [0, 1, 0]), lie = spin * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        b.add("bun", KitchenMaterial.matteFood(Paint.bun)) {
            for z in [Float(-1.1), 1.1] {
                $0.sphere(radius: 1.7, segments: 20, rings: 14, place: Place(at: p + spin.act([0, 1.3, z]), turn: spin, scale: [5, 0.95, 0.9]))
            }
        }
        b.add("sausage", KitchenMaterial.glazedFood(Paint.sausage)) {
            $0.cylinder(radius: 1.15, height: 15, segments: 16, place: Place(at: p + [0, 2.4, 0], turn: lie))
            for x in [Float(-7.5), 7.5] { $0.sphere(radius: 1.15, segments: 14, rings: 10, place: Place(at: p + spin.act([x, 2.4, 0]))) }
        }
        b.add("mustard", KitchenMaterial.glazedFood(Paint.mustard)) {
            var squiggle: [SIMD3<Float>] = []
            for k in 0...24 {
                let t = Float(k) / 24
                squiggle.append(p + spin.act([-6.4 + t * 12.8, 3.6, sin(t * 26) * 0.6]))
            }
            $0.tube(squiggle, radius: 0.3, sides: 8, reference: [0, 1, 0])
        }
    }

    private static func burger(at p: SIMD3<Float>, cheese: Bool, to b: inout KitchenBatch) {
        b.add("patty", KitchenMaterial.matteFood(KitchenPalette.chocolate.mixed(with: Paint.sausage, amount: 0.3))) {
            $0.lathe([[0, 0], [3.7, 0], [4, 0.6], [3.8, 1.5], [0, 1.7]], segments: 22, place: Place(at: p))
        }
        guard cheese else { return }
        b.add("cheese", KitchenMaterial.glazedFood(Paint.mustard)) {
            $0.box([6, 0.35, 6], place: Place(at: p + [0, 1.8, 0], turn: simd_quatf(angle: 0.5, axis: [0, 1, 0])))
        }
    }

    private static func corn(at p: SIMD3<Float>, turn: Float, to b: inout KitchenBatch) {
        let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
        b.add("corn", KitchenMaterial.glazedFood(Paint.corn)) {
            for k in 0..<13 {
                let x = -7.2 + Float(k) * 1.2, r = 1.75 - max(0, Float(k) - 8) * 0.18
                for j in 0..<10 {
                    let a = Float(j) / 10 * 2 * .pi + Float(k % 2) * 0.3
                    $0.sphere(radius: 0.66, segments: 7, rings: 5, place: Place(at: p + spin.act([x, cos(a) * r, sin(a) * r])))
                }
            }
        }
        b.add("husk", KitchenMaterial.matteFood(Paint.rind.mixed(with: Paint.lawn, amount: 0.5))) {
            $0.sphere(radius: 1.7, segments: 14, rings: 10, place: Place(at: p + spin.act([-9.4, 0, 0]), turn: spin, scale: [1.6, 0.9, 0.9]))
        }
    }

    // MARK: The cooler

    private static func coolerAndSlide() -> Entity {
        var b = KitchenBatch()
        let lo = SIMD2<Float>(30, -77), hi = SIMD2<Float>(65, -41), mid = (lo + hi) / 2, size = hi - lo
        b.add("coolerBody", KitchenMaterial.toyPaint(Paint.cooler)) {
            $0.box([size.x - 2, coolerTop - 5, size.y - 2], corner: 2, segments: 4, place: Place(at: [mid.x, (coolerTop - 5) / 2, mid.y]))
        }
        b.add("coolerLid", KitchenMaterial.toyPaint(KitchenPalette.chalk)) {
            $0.box([size.x, 5, size.y], corner: 1.6, segments: 4, place: Place(at: [mid.x, coolerTop - 2.5, mid.y]))
            // The handle, folded down across the front.
            $0.tube([[lo.x + 5, 15, hi.y - 0.4], [lo.x + 5, 8, hi.y + 1.6], [hi.x - 5, 8, hi.y + 1.6], [hi.x - 5, 15, hi.y - 0.4]], radius: 1.1, sides: 12, reference: [0, 0, 1])
        }
        b.add("coolerMat", KitchenMaterial.toyPaint(Paint.cooler.mixed(with: KitchenPalette.chalk, amount: 0.55))) {
            $0.box([size.x - 5, 0.5, size.y - 5], corner: 0.2, place: Place(at: [mid.x, coolerTop - 0.2, mid.y]))
        }
        // The towel, over the cooler's front edge and down to the table.
        let stripes = [Paint.mustard, KitchenPalette.chalk, Paint.lid, KitchenPalette.chalk, Paint.mustard]
        for (k, colour) in stripes.enumerated() {
            b.add("towel\(k % 5)", KitchenMaterial.linen(tint: colour)) {
                var path: [SIMD3<Float>] = [[50, coolerTop + 0.45, -46], [50, coolerTop + 0.45, -42]]
                for j in 0...14 {
                    let t = Float(j) / 14, ease = t * t * (3 - 2 * t)
                    path.append([50 - t * 7.5, coolerTop + 0.3 - ease * (coolerTop - 0.2), -39.5 + t * 22])
                }
                path.append([42, 0.4, -14])
                let off = (Float(k) - 2) * 1.8
                $0.ribbon(path.map { $0 + [off, 0, 0] }, across: [1, 0, 0], width: 1.8, thickness: 0.5, uvSize: 4)
            }
        }
        // The spatula, its blade under your feet and a lime to tip it.
        b.add("blade", KitchenMaterial.steel) {
            $0.box([10, 0.5, 9], corner: 0.24, place: Place(at: [47, 1.2, -31], turn: simd_quatf(angle: 0.12, axis: [0, 0, 1])))
            $0.tube([[51.5, 1.8, -31], [57, 4.6, -31], [62, 5.8, -31]], radius: 0.8, sides: 10, reference: [0, 0, 1])
        }
        b.add("spatulaHandle", KitchenMaterial.wood(.dark)) {
            $0.tube([[61, 5.6, -31], [70, 7.8, -31], [77, 9.4, -31]], radius: 1.5, sides: 14, reference: [0, 0, 1])
        }
        b.add("lime", KitchenMaterial.glazedFood(HexColor(0x86B83C))) { $0.sphere(radius: 2.4, place: Place(at: [57, 2, -31], scale: [1.15, 1, 1])) }
        return b.entity(name: "cooler", shadows: true)
    }

    // MARK: Round the edges

    private static func dressing() -> Entity {
        let root = Entity()
        root.name = "dressing"
        var b = KitchenBatch()
        squeezeBottle(Paint.lid, at: [-46, 0, -44], to: &b)
        squeezeBottle(Paint.mustard, at: [-57, 0, -36], to: &b)
        // Two wedges of watermelon standing on their rinds, behind them.
        for (at, turn) in [(SIMD3<Float>(-62, 21, -70), Float(0.35)), (SIMD3<Float>(-42, 19, -79), 0.1)] { melon(at: at, turn: turn, to: &b) }
        root.addChild(b.entity(name: "bottles", shadows: true))

        func stand(_ e: Entity, _ at: SIMD3<Float>, turn: Float = 0) {
            e.position = at
            e.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
            KitchenProps.castsShadows(e, true)
            root.addChild(e)
        }
        stand(KitchenProps.plateStack(unit: 0.9, count: 4), [58, 0, 22])
        stand(KitchenProps.cherryTomato(unit: 3.4), [-50, 0, 14])
        stand(KitchenProps.cherryTomato(unit: 2.9), [-54, 0, 6], turn: 1)
        stand(KitchenProps.lemon(unit: 1.3), [56, 0, 48], turn: 0.7)
        stand(KitchenProps.mug(unit: 1.3, tint: KitchenPalette.glazes[2]), [60, 0, 0], turn: 2.4)
        return root
    }

    /// A slice of watermelon hanging down from `at`, the middle of its flat edge.
    private static func melon(at: SIMD3<Float>, turn: Float, to b: inout KitchenBatch) {
        // Flat on the ground the slice's round side points to +z; stood up, that is down.
        let stood = simd_quatf(angle: turn, axis: [0, 1, 0]) * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        func half(_ r: Float) -> [SIMD2<Float>] { (0...18).map { let a = Float($0) / 18 * .pi; return [cos(a) * r, sin(a) * r] } }
        let size = at.y
        for (key, colour, r, thick) in [("rind", Paint.rind, size, Float(5)), ("pith", KitchenPalette.linen, size * 0.93, 5.3), ("flesh", Paint.melon, size * 0.87, 5.6)] {
            b.add(key, KitchenMaterial.glazedFood(colour)) { $0.plate(half(r), height: thick, place: Place(at: at + stood.act([0, -thick / 2, 0]), turn: stood)) }
        }
        b.add("seeds", KitchenMaterial.enamel(tint: KitchenPalette.rubber)) {
            for k in 0..<9 {
                let a = 0.3 + Float(k) * 0.32, d = size * (k % 2 == 0 ? 0.66 : 0.42)
                $0.sphere(radius: 0.7, segments: 8, rings: 6, place: Place(at: at + stood.act([cos(a) * d, 2.8, sin(a) * d]), turn: stood, scale: [0.7, 0.4, 1.1]))
                $0.sphere(radius: 0.7, segments: 8, rings: 6, place: Place(at: at + stood.act([cos(a) * d, -2.8, sin(a) * d]), turn: stood, scale: [0.7, 0.4, 1.1]))
            }
        }
    }

    private static func squeezeBottle(_ colour: HexColor, at p: SIMD3<Float>, to b: inout KitchenBatch) {
        b.add("bottle-\(colour.rgb)", KitchenMaterial.toyPaint(colour)) {
            $0.lathe([[0, 0], [5, 0], [5.4, 0.6], [5.4, 17], [4.8, 19], [0, 19]], segments: 28, place: Place(at: p))
            $0.lathe([[0, 0], [3.6, 0], [3.4, 1.2], [1.6, 3], [0.7, 8], [0, 8]], segments: 22, place: Place(at: p + [0, 19.6, 0]))
        }
        b.add("collar", KitchenMaterial.matteFood(colour.mixed(with: KitchenPalette.woodDark, amount: 0.3))) {
            $0.cylinder(radius: 4.9, height: 1.2, segments: 28, place: Place(at: p + [0, 19.4, 0]))
        }
    }
}
#endif
