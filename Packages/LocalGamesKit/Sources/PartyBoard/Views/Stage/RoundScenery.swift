#if os(iOS)
import Foundation
import RealityKit
import simd
import AppUI

/// What Lap Dash, Icing Splat and Kick-Off are played on and with. Scene units, half the host's.
@MainActor
enum RoundScenery {
    typealias Place = KitchenGeometry.Place
    private static let scale = Float(ArenaScene.scale)

    // MARK: Lap Dash

    /// The track's outline `off` from its middle, going round.
    private static func oval(_ off: Double, points: Int = 88) -> [SIMD2<Float>] {
        (0..<points).map { k in
            let p = LapDash.spot(at: Double(k) / Double(points) * LapDash.length, off: off)
            return SIMD2(Float(p.x), Float(p.y)) * scale
        }
    }

    private static func loop(_ off: Double, y: Float) -> [SIMD3<Float>] {
        var path = oval(off).map { SIMD3<Float>($0.x, y, $0.y) }
        path.append(path[0])
        return path
    }

    /// A baking tray, a loaf in the middle to drive round.
    static func tray() -> Entity {
        var b = KitchenBatch()
        let half = LapDash.width / 2
        b.add("tray", KitchenMaterial.steelBrushed) {
            $0.plate(oval(half + 6), height: 1.4, place: Place(at: [0, -2.4, 0]))
            $0.tube(loop(half + 4.4, y: 1.5), radius: 1.5, sides: 10, reference: [0, 1, 0])
            $0.tube(loop(half + 4.4, y: 0), radius: 1.5, sides: 10, reference: [0, 1, 0])
        }
        // Non-stick and dark, so everything on it stands out.
        b.add("floor", KitchenMaterial.toyPaint(HexColor(0x55606E))) { $0.plate(oval(half + 2), height: 1, place: Place(at: [0, -1, 0])) }
        // Piped lines: the way round, and a chequered start.
        b.add("line", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            let dashes = 34
            for k in 0..<dashes {
                let s = Double(k) / Double(dashes) * LapDash.length, at = LapDash.line(at: s)
                $0.box([0.9, 0.18, 3.4], corner: 0.08, place: Place(at: [Float(at.p.x) * scale, 0.05, Float(at.p.y) * scale], turn: turn(along: at.way.x, at.way.y)))
            }
        }
        for row in 0..<2 {
            for k in 0..<8 {
                let dark = (row + k) % 2 == 0
                b.add(dark ? "dark" : "light", KitchenMaterial.matteFood(dark ? HexColor(0x5A3320) : KitchenPalette.chalk)) {
                    let wide = Float(LapDash.width) * scale / 8
                    $0.box([wide, 0.2, 2], place: Place(at: [Float(LapDash.bend - half) * scale + (Float(k) + 0.5) * wide, 0.08, Float(row) * 2 - 1]))
                }
            }
        }
        // The loaf: crust, a paler top that has split along the middle, and seeds.
        let crust = HexColor(0xB4702F)
        for (k, layer) in [(0.0, Float(0), Float(5.6)), (2.6, 5.6, 1.5), (7, 7.1, 1.2), (13, 8.3, 0.8)].enumerated() {
            b.add("crust\(k)", KitchenMaterial.toyPaint(crust.mixed(with: HexColor(0xE3A85C), amount: Double(k) * 0.24))) {
                $0.plate(oval(-half - 1.5 - layer.0), height: layer.2, place: Place(at: [0, layer.1, 0]))
            }
        }
        b.add("split", KitchenMaterial.matteFood(HexColor(0xF3D9A4))) {
            for k in 0..<4 { $0.box([9, 0.5, 2], corner: 0.24, segments: 3, place: Place(at: [0, 9.1, Float(k) * 9 - 13.5], turn: simd_quatf(angle: 0.35, axis: [0, 1, 0]))) }
        }
        b.add("seed", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for k in 0..<26 {
                let a = Float(k) * 2.4, r = Float(k % 5) * 1.1 + 2
                $0.sphere(radius: 0.32, segments: 7, rings: 5, place: Place(at: [cos(a) * r * 1.4, 9.1, sin(a) * r * 3.4], turn: simd_quatf(angle: a, axis: [0, 1, 0]), scale: [1.7, 0.6, 1]))
            }
        }
        return b.entity(name: "tray", shadows: true)
    }

    /// Turns something whose length is along z to point along (x, y) of the host's floor.
    private static func turn(along x: Double, _ y: Double) -> simd_quatf { simd_quatf(angle: Float(atan2(x, y)), axis: [0, 1, 0]) }

    /// Someone's car: a sardine tin in their colour on four cookies, pointing along +x like a figure does.
    static func tin(_ colour: HexColor) -> Entity {
        var b = KitchenBatch()
        b.add("tin", KitchenMaterial.toyPaint(colour)) {
            // Floor and four walls, so whoever drives sits in it.
            $0.box([8, 0.5, 4.6], corner: 0.24, place: Place(at: [0, 1.1, 0]))
            for z in [Float(-2.3), 2.3] { $0.box([8.2, 2.1, 0.45], corner: 0.22, segments: 3, place: Place(at: [0, 2, z])) }
            $0.box([0.5, 2.1, 5], corner: 0.22, segments: 3, place: Place(at: [-4, 2, 0]))
            $0.box([1.8, 1.5, 5], corner: 0.6, segments: 4, place: Place(at: [4.1, 1.75, 0]))
        }
        b.add("steel", KitchenMaterial.steelBrushed) {
            for z in [Float(-2.3), 2.3] { $0.box([8.4, 0.32, 0.6], corner: 0.14, place: Place(at: [0, 3.05, z])) }
            $0.box([0.66, 0.32, 5.2], corner: 0.14, place: Place(at: [-4, 3.05, 0]))
            // The lid, rolled back behind.
            $0.cylinder(radius: 0.75, height: 5, segments: 14, place: Place(at: [-4.8, 3.5, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        for (k, at) in [SIMD3<Float>(2.6, 1.25, 2.85), [2.6, 1.25, -2.85], [-2.6, 1.25, 2.85], [-2.6, 1.25, -2.85]].enumerated() {
            let out: Float = at.z > 0 ? 1 : -1, flat = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            b.add("cookie", KitchenMaterial.matteFood(KitchenPalette.cookie)) { $0.cylinder(radius: 1.35, height: 0.8, segments: 18, place: Place(at: at, turn: flat)) }
            b.add("chip", KitchenMaterial.matteFood(HexColor(0x4A2A1A))) {
                for j in 0..<4 {
                    let a = Float(j) * 1.57 + Float(k)
                    $0.sphere(radius: 0.24, segments: 7, rings: 5, place: Place(at: at + [cos(a) * 0.75, sin(a) * 0.75, out * 0.4]))
                }
            }
        }
        return b.entity(name: "tin", shadows: true)
    }

    /// A pat of butter melting on the tray, to spin on.
    static func butter() -> Entity {
        var b = KitchenBatch()
        b.add("melt", KitchenMaterial.glazedFood(KitchenPalette.butter)) {
            $0.lathe([[2.9, 0.02], [2.6, 0.22], [0, 0.26]], segments: 26)
            $0.lathe([[1.4, 0.02], [1.2, 0.2], [0, 0.22]], segments: 18, place: Place(at: [2.1, 0, 1.2]))
        }
        b.add("pat", KitchenMaterial.toyPaint(KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.25))) {
            $0.box([3, 1.3, 3], corner: 0.35, segments: 4, place: Place(at: [0, 0.8, 0], turn: simd_quatf(angle: 0.5, axis: [0, 1, 0])))
        }
        return b.entity(name: "butter", shadows: true)
    }

    /// A chilli on a glowing patch: over it and away. The chilli is the child that turns.
    static func pepper() -> Entity {
        let root = Entity()
        root.name = "pepper"
        let hot = HexColor(0xE8542A)
        let glow = KitchenProps.model(KitchenMeshes.ring(radius: 3.1, width: 0.9), KitchenMaterial.unlit(HexColor(0xF6A23C)), name: "glow")
        glow.position.y = 0.12
        root.addChild(glow)
        var b = KitchenBatch()
        b.add("chilli", KitchenMaterial.glazedFood(hot)) {
            let bend: [SIMD3<Float>] = [[-2.3, 0.5, 0], [-1.2, 0.05, 0], [0.2, 0, 0], [1.5, 0.35, 0]], sizes: [Float] = [0.25, 0.65, 0.95, 1.05]
            for k in 0..<3 {
                for j in 0..<5 {
                    let t = Float(j) / 5, at = simd_mix(bend[k], bend[k + 1], SIMD3(repeating: t)), r = sizes[k] + (sizes[k + 1] - sizes[k]) * t
                    $0.sphere(radius: r, segments: 12, rings: 8, place: Place(at: at))
                }
            }
            $0.sphere(radius: 1.05, segments: 12, rings: 8, place: Place(at: bend[3]))
        }
        b.add("stalk", KitchenMaterial.matteFood(KitchenPalette.leaf)) {
            $0.sphere(radius: 0.85, segments: 10, rings: 7, place: Place(at: [2.1, 0.55, 0], scale: [0.6, 1, 1]))
            $0.tube([[2.3, 0.6, 0], [3, 0.9, 0], [3.4, 1.5, 0]], radius: 0.24, sides: 7, reference: [0, 0, 1])
        }
        let chilli = b.entity(name: "chilli", shadows: true)
        chilli.position.y = 2.6
        root.addChild(chilli)
        return root
    }

    // MARK: Icing Splat

    /// A giant biscuit with a crimped edge and rows of little holes.
    static func biscuit() -> Entity {
        var b = KitchenBatch()
        let half = Float(IcingSplat.half) * scale, dough = HexColor(0xE2B36F), baked = dough.mixed(with: HexColor(0x8A4F22), amount: 0.35)
        b.add("biscuit", KitchenMaterial.matteFood(dough)) { $0.box([half * 2 + 3, 4, half * 2 + 3], corner: 1.6, segments: 5, place: Place(at: [0, -2, 0])) }
        b.add("crimp", KitchenMaterial.matteFood(baked)) {
            let count = 15
            for k in 0...count {
                let at = Float(k) / Float(count) * (half * 2 + 1) - half - 0.5
                for side in [Float(-1), 1] {
                    $0.sphere(radius: 3.1, segments: 12, rings: 8, place: Place(at: [at, -2.1, side * (half + 1.2)], scale: [1, 0.7, 1]))
                    $0.sphere(radius: 3.1, segments: 12, rings: 8, place: Place(at: [side * (half + 1.2), -2.1, at], scale: [1, 0.7, 1]))
                }
            }
        }
        b.add("hole", KitchenMaterial.matteFood(baked.mixed(with: HexColor(0x5A3320), amount: 0.4))) {
            for i in 0..<5 { for j in 0..<5 { $0.lathe([[0.75, 0.03], [0, 0.04]], segments: 12, place: Place(at: [Float(i) * 20 - 40, 0, Float(j) * 20 - 40])) } }
        }
        return b.entity(name: "biscuit", shadows: true)
    }

    /// One patch of icing: a low mound a little wider than its patch, so neighbours run together.
    static func icing(_ colour: HexColor) -> Entity {
        var b = KitchenBatch()
        let r = Float(IcingSplat.patch) * scale * 0.74
        b.add("icing", KitchenMaterial.glazedFood(colour)) {
            $0.lathe([[r, 0.02], [r * 0.97, 0.4], [r * 0.84, 0.72], [r * 0.6, 0.88], [0, 0.94]], segments: 18)
        }
        return b.entity(name: "icing", shadows: false)
    }

    /// A dollop in the air.
    static func dollop(_ colour: HexColor) -> Entity {
        var b = KitchenBatch()
        b.add("dollop", KitchenMaterial.glazedFood(colour)) {
            $0.lathe([[0, -1.9], [1.5, -1.6], [2.3, -0.5], [2, 0.7], [1.2, 1.7], [0.5, 2.6], [0, 3.1]], segments: 20)
        }
        return b.entity(name: "dollop", shadows: true)
    }

    // MARK: Rolling Pin

    /// A sheet of rolled dough on a floured board.
    static func dough() -> Entity {
        var b = KitchenBatch()
        let w = Float(RollingPin.halfWidth) * scale, h = Float(RollingPin.halfLength) * scale, dough = HexColor(0xF1DDB0)
        b.add("dough", KitchenMaterial.matteFood(dough)) {
            $0.box([w * 2 + 5, 1.6, h * 2 + 5], corner: 0.78, segments: 5, place: Place(at: [0, -0.8, 0]))
            // Its edge is never quite straight.
            for k in 0..<34 {
                let t = Float(k) / 17 - 1, side: Float = k % 2 == 0 ? 1 : -1, r = 3 + Float((k * 5) % 4) * 0.5
                $0.sphere(radius: r, segments: 14, rings: 8, place: Place(at: [side * (w + 1.2), -0.85, t * h], scale: [0.9, 0.26, 1.3]))
                $0.sphere(radius: r, segments: 14, rings: 8, place: Place(at: [t * w, -0.85, side * (h + 1.4)], scale: [1.3, 0.26, 0.9]))
            }
        }
        b.add("flour", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for k in 0..<30 {
                let a = Float(k) * 2.4, r = 6 + Float((k * 17) % 40)
                $0.lathe([[0.9 + Float(k % 4) * 0.5, 0.01], [0, 0.06]], segments: 12, place: Place(at: [cos(a) * min(r, w - 3), 0.01, sin(a) * r * 1.15]))
            }
        }
        // Shapes already cut out of the corners.
        b.add("cut", KitchenMaterial.matteFood(dough.mixed(with: HexColor(0xA9713F), amount: 0.4))) {
            for (x, z, r) in [(Float(-28), Float(-40), Float(4.6)), (28, 41, 4.6), (27, -43, 3.4), (-29, 42, 3.4)] { $0.lathe([[r, 0.02], [0, 0.03]], segments: 28, place: Place(at: [x, 0, z])) }
        }
        return b.entity(name: "dough", shadows: true)
    }

    /// The pin, lying across x with its middle at the middle, so it turns about x as it rolls.
    static func rollingPin() -> Entity {
        var b = KitchenBatch()
        let half = Float(RollingPin.halfSpan) * scale, r = Float(RollingPin.pinRadius) * scale, across = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        b.add("wood", KitchenMaterial.toyPaint(HexColor(0xD49A5B))) {
            $0.lathe([[0, -half], [r * 0.86, -half], [r, -half + 1.1], [r, half - 1.1], [r * 0.86, half], [0, half]], segments: 40, place: Place(turn: across))
        }
        b.add("band", KitchenMaterial.toyPaint(HexColor(0xB4702F))) {
            // Rings and a few long marks, so everyone sees it turn.
            for x in [-half * 0.62, half * 0.62] { $0.lathe([[r + 0.06, x - 0.7], [r + 0.1, x], [r + 0.06, x + 0.7]], segments: 40, place: Place(turn: across)) }
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi, long = half * (k % 2 == 0 ? 0.7 : 0.45)
                $0.box([long, 0.16, 0.6], corner: 0.07, place: Place(at: [Float(k % 3) * 3 - 3, cos(a) * (r + 0.02), sin(a) * (r + 0.02)], turn: simd_quatf(angle: a, axis: [1, 0, 0])))
            }
        }
        b.add("handle", KitchenMaterial.toyPaint(KitchenPalette.tomato)) {
            for x in [Float(-1), 1] {
                $0.lathe([[0, 0], [r * 0.3, 0], [r * 0.34, 1.6], [r * 0.44, 3.4], [r * 0.36, 5.2], [0, 5.8]], segments: 20,
                         place: Place(at: [x * half, 0, 0], turn: simd_quatf(angle: -x * .pi / 2, axis: [0, 0, 1])))
            }
        }
        return b.entity(name: "pin", shadows: true)
    }

    // MARK: Kick-Off

    /// The lines on the board, breadsticks along its sides and across its corners, and a goal at each end.
    static func pitch() -> Entity {
        var b = KitchenBatch()
        let w = Float(KickOff.halfWidth) * scale, h = Float(KickOff.halfLength) * scale, g = Float(KickOff.goal) * scale, cut = Float(KickOff.corner) * scale
        // Planks across, light and dark by turns, inside the breadsticks.
        for k in 0..<8 {
            let long = h * 2 / 8, z = -h + (Float(k) + 0.5) * long, near = max(abs(z - long / 2), abs(z + long / 2)), wide = min(w, w + h - cut - near)
            b.add("plank\(k % 2)", KitchenMaterial.toyPaint(HexColor(k % 2 == 0 ? 0xA9713F : 0xBC8450))) {
                $0.box([wide * 2, 0.1, long], place: Place(at: [0, -0.02, z]))
            }
        }
        b.add("line", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.box([w * 2 - 3, 0.12, 0.6], place: Place(at: [0, 0.03, 0]))
            $0.torus(major: 10, minor: 0.3, segments: 44, sides: 6, place: Place(at: [0, 0.02, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]), scale: [1, 1, 0.3]))
            for end in [Float(-1), 1] {
                $0.box([g * 2 + 9, 0.12, 0.6], place: Place(at: [0, 0.03, end * (h - 12)]))
                for x in [Float(-1), 1] { $0.box([0.6, 0.12, 12], place: Place(at: [x * (g + 4.2), 0.03, end * (h - 6)])) }
            }
        }
        // Breadsticks.
        let crust = HexColor(0xD9A05B), r: Float = 1.25
        b.add("stick", KitchenMaterial.matteFood(crust)) {
            for x in [Float(-1), 1] {
                $0.tube([[x * (w + r), 1.1, -h + cut], [x * (w + r), 1.1, h - cut]], radius: r, sides: 12, reference: [0, 1, 0])
                for z in [Float(-1), 1] {
                    $0.tube([[x * (w + r), 1.1, z * (h - cut)], [x * (w - cut), 1.1, z * (h + r)]], radius: r, sides: 12, reference: [0, 1, 0])
                    $0.tube([[x * (w - cut), 1.1, z * (h + r)], [x * (g + r), 1.1, z * (h + r)]], radius: r, sides: 12, reference: [0, 1, 0])
                    $0.sphere(radius: r * 1.12, segments: 12, rings: 8, place: Place(at: [x * (w + r), 1.1, z * (h - cut)]))
                    $0.sphere(radius: r * 1.12, segments: 12, rings: 8, place: Place(at: [x * (w - cut), 1.1, z * (h + r)]))
                }
            }
        }
        b.add("salt", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            for k in 0..<44 {
                let x: Float = k % 2 == 0 ? 1 : -1, z = (Float(k) / 43 * 2 - 1) * (h - cut - 1), a = Float(k) * 1.3
                $0.box([0.35, 0.3, 0.35], place: Place(at: [x * (w + r) + cos(a) * r * 0.7, 1.1 + r * 0.72, z], turn: simd_quatf(angle: a, axis: [0, 1, 0])))
            }
        }
        // The goals: cocktail sticks with an olive on each corner, and a net of string.
        let tall: Float = 8, deep: Float = 7
        for end in [Float(-1), 1] {
            let z = end * (h + 0.6), back = end * (h + deep)
            b.add("wood", KitchenMaterial.wood(.light)) {
                for x in [-g, g] {
                    $0.cylinder(radius: 0.55, height: tall, segments: 10, place: Place(at: [x, tall / 2, z]))
                    $0.tube([[x, tall, z], [x, 0.2, back]], radius: 0.3, sides: 7)
                }
                $0.tube([[-g, tall, z], [g, tall, z]], radius: 0.55, sides: 10, reference: [0, 1, 0])
            }
            b.add("olive", KitchenMaterial.glazedFood(HexColor(0x7F9A3A))) {
                for x in [-g, g] { $0.sphere(radius: 1.35, segments: 14, rings: 10, place: Place(at: [x, tall + 0.4, z], scale: [1, 1.15, 1])) }
            }
            b.add("net", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
                for k in 0...8 {
                    let x = -g + Float(k) / 8 * g * 2
                    $0.tube([[x, tall, z], [x, 0.2, back]], radius: 0.12, sides: 5)
                }
                for k in 1...4 {
                    let t = Float(k) / 4
                    $0.tube([[-g, tall * (1 - t) + 0.1, z + (back - z) * t], [g, tall * (1 - t) + 0.1, z + (back - z) * t]], radius: 0.12, sides: 5, reference: [0, 1, 0])
                }
            }
        }
        return b.entity(name: "pitch", shadows: true)
    }
}
#endif
