#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// The Bake Sale Cup's 3D art (`RaceSceneArt` subclasses), by each scene's `art` key, and the pieces they share:
/// cupcakes, eggs, price cards and giant hands (merged into a few draws per scene with `RaceBatch`), the hazards'
/// models and motion, and a dusting of flour hanging in the afternoon light.
///
/// Everything is cream, wood, steel, flour and muted glaze; the players own the saturated colour. A prop goes in
/// only where it stands clear of the road (`isClear`), so nothing is ever in a kart's way that the race doesn't
/// know about.
@MainActor
enum BakeSaleCupArt {
    static let arts: [String: RaceSceneArt.Type] = [
        BakeSaleCup.MixingBowl.art: MixingBowlArt.self,
        BakeSaleCup.RollingOut.art: RollingOutArt.self,
        BakeSaleCup.IntoTheOven.art: IntoTheOvenArt.self,
        BakeSaleCup.SaleTable.art: SaleTableArt.self,
    ]

    /// Scene units per centimetre (as the rest of the giant kitchen).
    static let unit = DinnerCupArt.unit

    // MARK: Colours

    static let flour = BakeSaleSurfaces.base(.flour)
    static let dough = BakeSaleSurfaces.base(.dough)
    static let icing = BakeSaleSurfaces.base(.icing)
    static let cake = KitchenPalette.cookie.mixed(with: KitchenPalette.crust, amount: 0.3)
    static let paperCase = KitchenPalette.cardStock.mixed(with: KitchenPalette.linen, amount: 0.5)
    static let eggShell = HexColor(0xF1E2CC)
    static let yolk = KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25)
    static let pulp = HexColor(0xCFC6B8)
    /// Muted glazes for icing, cards and enamel (never a player colour).
    static func glaze(_ i: Int, _ softer: Double = 0.4) -> HexColor {
        KitchenPalette.glazes[((i % 4) + 4) % 4].mixed(with: KitchenPalette.ceramic, amount: softer)
    }

    // MARK: Where things go

    /// True when something `radius` across stood at lap fraction `f`, `lateral` across, is clear of every part of
    /// the road and its rails (and of any of `avoid`'s circles).
    static func isClear(_ kit: RaceSceneKit, at f: Double, lateral: Double, radius: Double,
                        avoid: [(Vec2, Double)] = []) -> Bool {
        let p = kit.scene.track.pose(atDistance: (f - floor(f)) * kit.scene.lapLength, lateralOffset: lateral).position
        return isClear(kit, p, radius: radius, avoid: avoid)
    }

    static func isClear(_ kit: RaceSceneKit, _ p: Vec2, radius: Double, avoid: [(Vec2, Double)] = []) -> Bool {
        let rail = RaceTrackShape.railInner(halfWidth: kit.scene.track.halfWidth) + 12
        guard kit.scene.track.closestPoint(to: p).distance > rail + radius else { return false }
        return !avoid.contains { (p - $0.0).length < $0.1 + radius }
    }

    /// `lateral` pushed out (keeping its side) until something `radius` across there stands clear of the rails.
    static func beside(_ kit: RaceSceneKit, _ lateral: Double, radius: Double) -> Double {
        let rail = RaceTrackShape.railInner(halfWidth: kit.scene.track.halfWidth) + 18
        return (lateral < 0 ? -1 : 1) * max(abs(lateral), rail + radius)
    }

    /// Stands `entity` on the worktop beside the road (`DinnerCupArt.onWorktop`), `lateral` out (pushed clear of
    /// the rails), if it is clear of the rest of the road there too.
    @discardableResult
    static func stand(_ entity: Entity, kit: RaceSceneKit, at f: Double, lateral: Double, radius: Double,
                      turn: Float = 0, avoid: [(Vec2, Double)] = []) -> Entity? {
        let lateral = beside(kit, lateral, radius: radius)
        guard isClear(kit, at: f, lateral: lateral, radius: radius, avoid: avoid) else { return nil }
        return DinnerCupArt.onWorktop(entity, kit: kit, at: f, lateral: lateral, turn: turn)
    }

    /// A run of slabs following the road from `from` to `to` (as `DinnerCupArt.slabRun`), added to `batch` under
    /// `key` so the whole run is one draw: `lateral` across, `width` wide, `height` tall, standing on the worktop
    /// (or `base` above the road when not `fromWorktop`).
    static func slabs(_ batch: inout RaceBatch, _ key: String, _ material: @autoclosure () -> any RealityKit.Material,
                      kit: RaceSceneKit, from: Double, to: Double, lateral: Double, width: Float, height: Float,
                      base: Float = 0, fromWorktop: Bool = true) {
        let step = 0.008
        let length = Float(step * kit.scene.lapLength) * 1.18
        batch.add(key, material()) { g in
            var f = from
            while f < to - 1e-6 {
                let mid = min(f + step / 2, to)
                var p = kit.roadPoint(at: mid, lateral: lateral)
                p.y = (fromWorktop ? 0 : p.y) + base + height / 2
                g.box([length, height, width], place: .init(at: p, turn: kit.roadTurn(at: mid)))
                f += step
            }
        }
    }

    /// A point on the worktop (y = 0) at lap fraction `f`, `lateral` across.
    static func worktop(_ kit: RaceSceneKit, at f: Double, lateral: Double) -> SIMD3<Float> {
        var p = kit.roadPoint(at: f, lateral: lateral)
        p.y = 0
        return p
    }

    // MARK: Bakes (added to a batch, so a whole tray draws in a few calls)

    /// A cupcake `r` across its top at `at` (its foot): a paper case, the risen cake and a swirl of icing.
    static func addCupcake(_ b: inout RaceBatch, at: SIMD3<Float>, r: Float, icing: HexColor) {
        let casing: [SIMD2<Float>] = [[0, 0], [r * 0.74, 0], [r * 0.78, r * 0.06], [r * 0.98, r * 0.82],
                                      [r, r * 0.86], [0, r * 0.86]]
        b.add("case", KitchenMaterial.matteFood(paperCase)) { $0.lathe(casing, segments: 14, place: .init(at: at)) }
        b.add("cake", KitchenMaterial.matteFood(cake)) {
            $0.sphere(radius: 1, segments: 12, rings: 6,
                      place: .init(at: at + [0, r * 0.84, 0], scale: [r * 0.97, r * 0.45, r * 0.97]))
        }
        b.add("icing-\(icing.rgb)", KitchenMaterial.glazedFood(icing)) { g in
            let flat = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
            g.torus(major: r * 0.55, minor: r * 0.24, segments: 12, sides: 5,
                    place: .init(at: at + [0, r * 1.12, 0], turn: flat))
            g.torus(major: r * 0.3, minor: r * 0.2, segments: 10, sides: 5,
                    place: .init(at: at + [0, r * 1.36, 0], turn: flat))
            g.sphere(radius: r * 0.16, segments: 8, rings: 5, place: .init(at: at + [0, r * 1.55, 0]))
        }
    }

    /// A round cookie `r` across lying at `at`, with a few darker chips.
    static func addCookie(_ b: inout RaceBatch, at: SIMD3<Float>, r: Float, seed: Int) {
        b.add("cookie", KitchenMaterial.matteFood(KitchenPalette.cookie)) {
            $0.cylinder(radius: r, height: r * 0.22, segments: 14, place: .init(at: at + [0, r * 0.11, 0]))
        }
        var rng = TrackRandom(seed: UInt64(seed &* 7919 &+ 17))
        b.add("chip", KitchenMaterial.matteFood(KitchenPalette.chocolate)) { g in
            for _ in 0..<4 {
                let a = rng.double(0...6.28), d = Float(rng.double(0.2...0.7)) * r
                g.sphere(radius: r * 0.13, segments: 6, rings: 3,
                         place: .init(at: at + [cos(Float(a)) * d, r * 0.24, sin(Float(a)) * d], scale: [1, 0.6, 1]))
            }
        }
    }

    /// An egg `h` tall standing (or lying, `turn`) with its middle at `at`.
    static func addEgg(_ b: inout RaceBatch, at: SIMD3<Float>, h: Float,
                       turn: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])) {
        b.add("egg", KitchenMaterial.matteFood(eggShell)) {
            $0.sphere(radius: 1, segments: 14, rings: 8, place: .init(at: at, turn: turn, scale: [h * 0.37, h / 2, h * 0.37]))
        }
    }

    /// A folded price card (a tent of card) standing at `at` facing along `turn`, with a band of `colour` across
    /// it and a round sticker: no writing.
    static func addPriceCard(_ b: inout RaceBatch, at: SIMD3<Float>, turn: simd_quatf, colour: HexColor) {
        for side: Float in [-1, 1] {
            let lean = turn * simd_quatf(angle: side * 0.32, axis: [1, 0, 0])
            let face = at + turn.act([0, 14, side * 4.5])
            b.add("card", KitchenMaterial.matteFood(KitchenPalette.cardStock)) {
                $0.box([34, 30, 1.2], place: .init(at: face, turn: lean))
            }
            b.add("cardBand-\(colour.rgb)", KitchenMaterial.matteFood(colour)) {
                $0.box([34.4, 6, 1.4], place: .init(at: face + lean.act([0, 8, 0]), turn: lean))
            }
            b.add("sticker", KitchenMaterial.glazedFood(KitchenPalette.butter.mixed(with: KitchenPalette.ceramic, amount: 0.3))) {
                $0.cylinder(radius: 4.5, height: 1.6, segments: 12,
                            place: .init(at: face + lean.act([8, -3, side * 0.4]),
                                         turn: lean * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
    }

    // MARK: Hands and the things they hold

    /// A giant hand reaching down from above and to the left of the road, its fingertips round `grip` (scene units
    /// above the origin), in a sleeve of `sleeve`. The origin is where what it holds meets the road.
    static func hand(kit: RaceSceneKit, grip: Float, sleeve: HexColor) -> Entity {
        let root = Entity()
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
        for k in 0..<4 {
            let x = (Float(k) - 1.5) * 8.5
            kit.part(kit.roundBox, skin, size: [7, 24, 7], at: [x, grip + 6, -13], in: root,
                     turn: simd_quatf(angle: 0.25, axis: [1, 0, 0]))
        }
        kit.part(kit.roundBox, skin, size: [38, 14, 30], at: [0, grip + 22, -24], in: root)
        kit.part(kit.roundBox, skin, size: [8, 20, 8], at: [-21, grip + 10, -6], in: root,
                 turn: simd_quatf(angle: 0.45, axis: [0, 0, 1]))
        let lean = simd_quatf(angle: -0.55, axis: [1, 0, 0])
        kit.part(kit.cylinder, skin, size: [14, 34, 14], at: [0, grip + 40, -46], in: root, turn: lean)
        kit.part(kit.cylinder, KitchenMaterial.matteFood(KitchenPalette.chalk), size: [18, 12, 18],
                 at: [0, grip + 56, -58], in: root, turn: lean)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(sleeve), size: [21, 220, 21], at: [0, grip + 150, -120],
                 in: root, turn: lean)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// The sleeves the giant bakers and customers wear (muted, never a player colour).
    static let sleeves: [HexColor] = [HexColor(0x6F8FAF), HexColor(0xB07F6A), HexColor(0x7E9A7A), HexColor(0x9C8AA8)]

    /// A hand holding a cupcake by its case.
    static func handWithCupcake(kit: RaceSceneKit, sleeve: HexColor) -> Entity {
        let root = hand(kit: kit, grip: 20, sleeve: sleeve)
        var b = RaceBatch()
        addCupcake(&b, at: .zero, r: 18, icing: glaze(2))
        root.addChild(b.entity(name: "cupcake"))
        return root
    }

    /// A hand setting a cookie down.
    static func handWithCookie(kit: RaceSceneKit, sleeve: HexColor) -> Entity {
        let root = hand(kit: kit, grip: 4, sleeve: sleeve)
        var b = RaceBatch()
        addCookie(&b, at: .zero, r: 24, seed: 3)
        root.addChild(b.entity(name: "cookie"))
        return root
    }

    // MARK: Motion

    /// Sweeps `e` across the road through a hazard's cycle (a spatula scraping, a piping bag, hot air): hidden while
    /// idle, lowering in at the side it comes from as it warns (a little shake near the end), right across while it
    /// acts, the way its shove goes (left to right for a spin).
    static func sweep(_ e: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                      time: Double, high: Float = 140) {
        var direction: Float = 1
        if case let .knock(speed) = trap.hazard.effect, speed < 0 { direction = -1 }
        let reach = Float(trap.hazard.halfWidth) + 20
        let start = -direction * reach
        switch phase {
        case .idle:
            Race3DScene.setEnabled(e, false)
        case .warning:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            let eased = t * t * (3 - 2 * t)
            let shake: Float = t > 0.66 ? Float(sin(time * 40)) * 2 : 0
            e.position = [shake, high * (1 - eased), start]
        case .acting:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            e.position = [0, 0, start + direction * 2 * reach * t * t * (3 - 2 * t)]
        }
    }

    /// Something tipped or shaken over the road (a scoop, a sifter): `tool` comes down and tips or shakes while
    /// it acts, and `heap` (a soft mound on the road) grows under it and stays until the go is over.
    static func pour(tool: Entity, heap: Entity, phase: RaceSceneCourse.Phase, through: Double, time: Double,
                     shake: Bool) {
        switch phase {
        case .idle:
            Race3DScene.setEnabled(tool, false)
            Race3DScene.setEnabled(heap, false)
        case .warning:
            Race3DScene.setEnabled(tool, true)
            Race3DScene.setEnabled(heap, false)
            let t = Float(through)
            tool.position = [0, 260 - 170 * t * t * (3 - 2 * t), 0]
            tool.orientation = simd_quatf(angle: Float(sin(time * 2)) * 0.06 * (1 - t), axis: [1, 0, 0])
        case .acting:
            Race3DScene.setEnabled(tool, true)
            Race3DScene.setEnabled(heap, true)
            let t = Float(through)
            tool.position = [shake ? Float(sin(time * 30)) * 6 : 0, 90 + (t > 0.8 ? (t - 0.8) * 600 : 0), 0]
            tool.orientation = shake ? simd_quatf(angle: Float(sin(time * 30)) * 0.08, axis: [1, 0, 0])
                : simd_quatf(angle: -0.9 * min(1, t * 5), axis: [1, 0, 0])
            let grow = min(1, t * 4) * (t > 0.85 ? max(0.2, 1 - (t - 0.85) / 0.15) : 1)
            heap.scale = [grow, max(0.05, grow), grow]
        }
    }

    /// A soft mound of flour `r` across on the road, its foot at the origin.
    static func heap(r: Float) -> Entity {
        var b = RaceBatch()
        b.add("heap", KitchenMaterial.matteFood(flour)) { g in
            g.sphere(radius: 1, segments: 16, rings: 8, place: .init(scale: [r, r * 0.32, r]))
            g.sphere(radius: 1, segments: 10, rings: 6, place: .init(at: [r * 0.3, r * 0.18, -r * 0.2],
                                                                      scale: [r * 0.5, r * 0.22, r * 0.45]))
        }
        return b.entity(name: "heap")
    }

    // MARK: Flour in the air

    /// A dusting of flour hanging in the afternoon light: a few hundred tiny specks spread over the play area at
    /// kart height and above, drawn as one mesh (one draw), drifting slowly (`driftMotes`).
    static func flourMotes(_ kit: RaceSceneKit, count: Int = 260, seed: UInt64) -> Entity {
        guard let bounds = kit.scene.track.bounds else { return Entity() }
        var rng = TrackRandom(seed: seed)
        var b = RaceBatch()
        let n = Int(Double(count) * min(1, GraphicsSettings.profile.propDensity + 0.25))
        b.add("mote", KitchenMaterial.unlit(KitchenPalette.chalk, opacity: 0.85)) { g in
            for _ in 0..<n {
                let x = Float(rng.double((bounds.min.x - 300)...(bounds.max.x + 300)))
                let z = Float(rng.double((bounds.min.y - 300)...(bounds.max.y + 300)))
                let y = Float(rng.double(18...240))
                let r = Float(rng.double(0.5...1.2))
                g.sphere(radius: r, segments: 5, rings: 3, place: .init(at: [x, y, z]))
            }
        }
        let e = b.entity(name: "flourMotes")
        kit.root.addChild(e)
        return e
    }

    /// Drifts the motes: a slow sway and fall, round and round, a little quicker with `stir`.
    static func driftMotes(_ e: Entity, time: Double, stir: Float = 1) {
        let t = Float(time)
        e.position = [sin(t * 0.13 * stir) * 30, sin(t * 0.21 * stir) * 8, cos(t * 0.11 * stir) * 30]
    }

    /// The window's warm afternoon light lying across the worktop near `f`.
    static func sunPatch(_ kit: RaceSceneKit, at f: Double, lateral: Double, size: Float) {
        let pool = KitchenAtmosphere.lightPool(width: size, depth: size * 0.6, strength: 0.3)
        pool.position = worktop(kit, at: f, lateral: lateral) + [0, 0.4, 0]
        pool.orientation = kit.roadTurn(at: f) * simd_quatf(angle: 0.5, axis: [0, 1, 0])
        kit.root.addChild(pool)
    }
}

// MARK: - The road's own pieces

extension RaceSpill {
    /// True when the wheels leave a trail of soft puffs behind them on `surface` (flour, packed snow), not drops.
    static func puffs(_ surface: RaceScene.Surface) -> Bool { surface.look == .flour || surface.look == .snow }
}

extension RaceSceneDressing {
    /// A cooling rack's wires along the segments `keep` accepts, at the road's height: round wires along the road a
    /// little apart, cross wires every few units, and a heavier rod along each edge for the frame, all merged into
    /// one draw, with a faint shadow of the grid lying on the worktop below.
    static func rackWires(_ f: RaceTrackPieces.Frame, keep: (Int) -> Bool) -> Entity {
        let root = Entity()
        root.name = "rackWires"
        let n = f.count
        guard n >= 3 else { return root }
        var b = RaceBatch()
        let hw = Float(f.halfWidth)
        let top = Race3DScene.deckTop
        let cross: Float = 13
        var carried: Float = 0
        for i in 0..<n where keep(i) {
            let j = (i + 1) % n
            let a = Race3DScene.world(f.points[i], y: top + f.hill(i))
            let c = Race3DScene.world(f.points[j], y: top + f.hill(j))
            let along = c - a
            let length = simd_length(along)
            guard length > 0.01 else { continue }
            let mid = (a + c) / 2
            let heading = atan2(Double(along.z), Double(along.x))
            let turn = Race3DScene.rotation(heading: heading)
            let rise = simd_quatf(angle: asin(max(-1, min(1, along.y / length))), axis: [0, 0, 1])
            let right = Race3DScene.world(f.rights[i], y: 0)
            // Wires along the road, and the frame's heavier rods at the edges.
            b.add("wire", KitchenMaterial.steel) { g in
                for k in stride(from: -hw + 9, through: hw - 9, by: 11.5) {
                    g.box([length + 0.6, 1.8, 1.8], place: .init(at: mid + right * k + [0, -1.2, 0], turn: turn * rise))
                }
            }
            b.add("frame", KitchenMaterial.steelBrushed) { g in
                for k in [-hw, hw] {
                    g.box([length + 0.6, 4, 4], place: .init(at: mid + right * k + [0, -1.5, 0], turn: turn * rise))
                }
            }
            // Cross wires every `cross` units, just under the long ones.
            var d = cross - carried
            while d < length {
                let p = a + along * (d / length)
                b.add("wire", KitchenMaterial.steel) { g in
                    g.box([1.8, 1.8, 2 * hw], place: .init(at: p + [0, -2.6, 0], turn: turn))
                }
                d += cross
            }
            carried = (carried + length).truncatingRemainder(dividingBy: cross)
        }
        root.addChild(b.entity(name: "rack"))
        // The grid's soft shadow on the worktop.
        if let shade = Race3DScene.strip(f.points, f.rights, from: -f.halfWidth, to: f.halfWidth, y: 0.5,
                                         heights: nil, segments: keep) {
            let e = ModelEntity(mesh: shade, materials: [KitchenMaterial.contactShadow(strength: 0.3)])
            e.components.set(DynamicLightShadowComponent(castsShadow: false))
            root.addChild(e)
        }
        return root
    }
}

// MARK: - 1. Mixing Bowl

/// Mixing Bowl: the giant mixing bowl with the batter in it and the stand mixer over it, the egg carton chicane,
/// the flour bag that spilt, the scale, the butter dish and the sugar, and flour in the air. When the mixer is
/// turned up the beater spins faster and flour puffs up over the rim.
@MainActor
final class MixingBowlArt: RaceSceneArt {
    private var beater: Entity?
    private var puffs: Entity?
    private var motes: Entity?
    private var spin: Float = 0
    private var lastTime: Double?

    override func build(in kit: RaceSceneKit) {
        let a = BakeSaleCupArt.self
        let m = BakeSaleCup.MixingBowl.self
        let u = a.unit
        let centre = m.middle
        let bowlKeep = [(centre, m.rimRadius + 40)]
        let top = Race3DScene.deckTop

        // The bowl: a glazed outside with a band, the cream inside and the batter in it.
        var bowl = RaceBatch()
        // The lip's top sits just under the road where the road crosses it.
        let rim = Float(m.rimRadius), rimY = top + Float(m.rim) - 5
        let floorY = top + Float(m.floor) - 0.6
        let outside: [SIMD2<Float>] = [[0, 0], [360, 0], [372, 3], [420, 14], [478, 34], [522, 56], [rim + 4, rimY - 3],
                                       [rim + 6, rimY + 1]]
        let inside: [SIMD2<Float>] = [[rim + 6, rimY + 1], [rim - 2, rimY + 4], [rim - 10, rimY], [rim - 20, floorY + 24],
                                      [rim - 28, floorY + 4], [rim - 30, floorY]]
        let at = Race3DScene.world(centre, y: 0)
        bowl.add("bowlOut", KitchenMaterial.ceramic(tint: a.glaze(1, 0.55))) {
            $0.lathe(outside, segments: 72, place: .init(at: at))
        }
        bowl.add("bowlBand", KitchenMaterial.ceramic(tint: a.glaze(1, 0.2))) {
            $0.torus(major: 500, minor: 5, segments: 72, sides: 6,
                     place: .init(at: at + [0, 44, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        bowl.add("bowlIn", KitchenMaterial.ceramic(tint: KitchenPalette.ceramic)) {
            $0.lathe(inside, segments: 72, place: .init(at: at))
        }
        // The batter fills the bowl to the road's level, clinging a little up the side.
        // (Drawn from the wall in toward the middle, so it faces up.)
        let batter: [SIMD2<Float>] = [[rim - 29, floorY + 8], [rim - 36, floorY + 3], [rim - 60, floorY], [0, floorY]]
        bowl.add("batter", KitchenMaterial.matteFood(a.dough.mixed(with: KitchenPalette.butter, amount: 0.15))) {
            $0.lathe(batter, segments: 72, place: .init(at: at))
        }
        // Swirls in the batter round the beater.
        bowl.add("batterSwirl", KitchenMaterial.glazedFood(a.dough.mixed(with: KitchenPalette.chalk, amount: 0.3))) { g in
            for k in 0..<3 {
                g.torus(major: 90 + Float(k) * 70, minor: 4, sweep: 4.2, segments: 30, sides: 5,
                        place: .init(at: at + [0, floorY + 1, 0],
                                     turn: simd_quatf(angle: Float(k) * 1.9, axis: [0, 1, 0])
                                        * simd_quatf(angle: .pi / 2, axis: [1, 0, 0]),
                                     scale: [1, 1, 0.4]))
            }
        }
        kit.root.addChild(bowl.entity(name: "bowl"))
        let bowlShadow = KitchenAtmosphere.edgeShade(length: rim * 2.1, width: rim * 2.1, strength: 0.25)
        bowlShadow.position = at + [0, 0.3, 0]
        kit.root.addChild(bowlShadow)

        // The stand mixer beside the bowl, its head reaching over the middle and the beater turning in the batter.
        // The mixer stands `reach` east of the bowl's middle; its head runs from its column back over the middle.
        let reach = Float(m.rimRadius) + 240
        let mixerAt = centre + Vec2(Double(reach), 0)
        var mixer = RaceBatch()
        let enamel = KitchenMaterial.enamel(tint: a.glaze(3, 0.45))
        let base = Race3DScene.world(mixerAt, y: 0)
        let headLength = reach + 120, headMid = -(reach + 20) / 2
        mixer.add("enamel", enamel) { g in
            g.box([340, 60, 260], corner: 24, place: .init(at: base + [-10, 30, 0]))
            g.box([170, 520, 210], corner: 60, place: .init(at: base + [40, 300, 0]))
            g.box([headLength, 160, 200], corner: 70, place: .init(at: base + [headMid, 600, 0]))
        }
        mixer.add("chrome", KitchenMaterial.steel) { g in
            g.cylinder(radius: 46, height: 30, segments: 24,
                       place: .init(at: base + [headMid - headLength / 2 - 10, 600, 0],
                                    turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
            g.box([headLength - 10, 10, 202], place: .init(at: base + [headMid, 530, 0]))
            g.cylinder(radius: 16, height: 480, segments: 14,
                       place: .init(at: Race3DScene.world(centre, y: 280)))
        }
        mixer.add("knob", KitchenMaterial.toyPaint(KitchenPalette.cardStock)) { g in
            g.cylinder(radius: 20, height: 16, segments: 16,
                       place: .init(at: base + [40, 420, 108], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        let mixerEntity = mixer.entity(name: "mixer")
        kit.root.addChild(mixerEntity)
        // The flat beater: a rounded frame on the shaft, turning.
        let paddle = Entity()
        var p = RaceBatch()
        p.add("beater", KitchenMaterial.steelBrushed) { g in
            g.box([150, 14, 14], corner: 6, place: .init(at: [0, 110, 0]))
            for side: Float in [-1, 1] {
                g.box([14, 110, 14], corner: 6, place: .init(at: [side * 68, 58, 0],
                                                              turn: simd_quatf(angle: side * 0.18, axis: [0, 0, 1])))
            }
            g.box([90, 12, 12], corner: 5, place: .init(at: [0, 8, 0]))
            g.box([12, 100, 12], place: .init(at: [0, 60, 0]))
        }
        paddle.addChild(p.entity(name: "paddle"))
        paddle.position = Race3DScene.world(centre, y: floorY - 4)
        kit.root.addChild(paddle)
        beater = paddle

        // Flour puffing up over the rim once the mixer's turned up (hidden until then).
        var puff = RaceBatch()
        var rng = TrackRandom(seed: 0xF10_0B)
        puff.add("puff", KitchenMaterial.matteFood(a.flour)) { g in
            for _ in 0..<14 {
                let ang = rng.double(-0.9...0.9) + .pi / 2 + .pi
                let r = Float(m.rimRadius) + Float(rng.double(-30...10))
                let s = Float(rng.double(14...30))
                g.sphere(radius: 1, segments: 10, rings: 6,
                         place: .init(at: Race3DScene.world(centre + Vec2(angle: ang) * Double(r), y: rimY + s * 0.6 + Float(rng.double(0...30))),
                                      scale: [s, s * 0.7, s]))
            }
        }
        let puffEntity = puff.entity(name: "puffs")
        Race3DScene.setEnabled(puffEntity, false)
        kit.root.addChild(puffEntity)
        puffs = puffEntity

        // The egg carton chicane: a carton either side, eggs in their cups, the lid stood up on the left.
        var eggs = RaceBatch()
        let carton = KitchenMaterial.matteFood(a.pulp)
        for side in [-1.0, 1.0] {
            a.slabs(&eggs, "carton", carton, kit: kit, from: m.carton.from + 0.004, to: m.carton.to - 0.004,
                    lateral: side * 176, width: 52, height: 34)
        }
        var f = m.carton.from + 0.01
        var k = 0
        while f < m.carton.to - 0.008 {
            for side in [-1.0, 1.0] where (k + Int(side + 1)) % 5 != 0 {
                let p = a.worktop(kit, at: f, lateral: side * 176) + [0, 46, 0]
                a.addEgg(&eggs, at: p, h: 30)
                eggs.add("cup", carton) { g in
                    g.cylinder(radius: 15, height: 8, segments: 12, place: .init(at: p + [0, -10, 0]))
                }
            }
            f += 0.0075
            k += 1
        }
        a.slabs(&eggs, "carton", carton, kit: kit, from: m.carton.from + 0.01, to: m.carton.to - 0.01, lateral: -216,
                width: 6, height: 70)
        // Two eggs already broken: shells on the worktop by the chicane.
        for (fr, lat) in [(m.carton.from - 0.006, 175.0), (m.carton.to + 0.01, -190.0)]
        where a.isClear(kit, at: fr, lateral: a.beside(kit, lat, radius: 24), radius: 24) {
            let p = a.worktop(kit, at: fr, lateral: a.beside(kit, lat, radius: 24))
            eggs.add("shell", KitchenMaterial.matteFood(a.eggShell)) { g in
                g.lathe([[0, 0], [10, 1], [13, 6], [12, 9], [11, 8], [9, 4], [0, 3]], segments: 12,
                        place: .init(at: p))
                g.lathe([[0, 0], [9, 1], [12, 5], [11, 8], [10, 7], [8, 3], [0, 2]], segments: 12,
                        place: .init(at: p + [22, 0, 8], turn: simd_quatf(angle: 0.4, axis: [1, 0, 0])))
            }
        }
        kit.root.addChild(eggs.entity(name: "eggs"))

        // The flour bag that spilt, lying by the dunes, and soft drifts of flour heaped on the verges.
        var dunes = RaceBatch()
        let paper = KitchenMaterial.matteFood(HexColor(0xE9DCC6))
        do {
            let bag = Entity()
            kit.part(kit.box, paper, size: [200, 120, 150], at: [0, 60, 0], in: bag)
            kit.part(kit.box, KitchenMaterial.matteFood(a.glaze(1, 0.3)), size: [204, 34, 152], at: [0, 70, 0], in: bag)
            kit.part(kit.box, paper, size: [40, 100, 140], at: [118, 52, 0], in: bag,
                     turn: simd_quatf(angle: 0.5, axis: [0, 0, 1]))
            a.stand(bag, kit: kit, at: 0.69, lateral: -250, radius: 110, turn: 0.3)
        }
        var rngD = TrackRandom(seed: 0xD0E5)
        dunes.add("drift", KitchenMaterial.matteFood(a.flour)) { g in
            for range in [m.dunes, m.drift] {
                var fr = range.from
                while fr < range.to {
                    for side in [-1.0, 1.0] {
                        // On the verge, inside the rails: soft drifts the karts plough through.
                        let lat = side * rngD.double(100...128)
                        let r = Float(rngD.double(18...42))
                        g.sphere(radius: 1, segments: 12, rings: 6,
                                 place: .init(at: a.worktop(kit, at: fr, lateral: lat) + [0, Race3DScene.deckTop - 2, 0],
                                              scale: [r, r * Float(rngD.double(0.18...0.32)), r * 0.8]))
                    }
                    fr += 0.006
                }
            }
            // The spill fanning out from the bag's mouth.
            for _ in 0..<7 {
                let p = a.worktop(kit, at: 0.69 + rngD.double(-0.012...0.012), lateral: -rngD.double(150...200))
                let r = Float(rngD.double(26...46))
                g.sphere(radius: 1, segments: 12, rings: 6, place: .init(at: p, scale: [r, r * 0.25, r]))
            }
        }
        kit.root.addChild(dunes.entity(name: "dunes"))

        // A kitchen scale with a bowl of sugar, the butter dish by the butter, the sugar canister and utensils.
        let scale = Entity()
        kit.part(kit.roundBox, KitchenMaterial.enamel(tint: KitchenPalette.cardStock), size: [150, 30, 130],
                 at: [0, 15, 0], in: scale)
        kit.part(kit.cylinder, KitchenMaterial.steelBrushed, size: [64, 6, 64], at: [0, 33, 0], in: scale)
        let sugarBowl = KitchenProps.bowl(unit: u * 1.2)
        sugarBowl.position = [0, 36, 0]
        scale.addChild(sugarBowl)
        a.stand(scale, kit: kit, at: 0.96, lateral: -240, radius: 90, avoid: bowlKeep)
        let dish = Entity()
        kit.part(kit.roundBox, KitchenMaterial.ceramic(tint: a.glaze(3, 0.6)), size: [130, 10, 80], at: [0, 5, 0], in: dish)
        kit.part(kit.roundBox, KitchenMaterial.matteFood(KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.3)),
                 size: [90, 34, 48], at: [0, 27, 0], in: dish)
        a.stand(dish, kit: kit, at: 0.8, lateral: 210, radius: 80, avoid: bowlKeep)
        a.stand(KitchenProps.canister(unit: u * 1.6, tint: a.glaze(0, 0.6)), kit: kit, at: 0.86, lateral: -230,
                radius: 70, avoid: bowlKeep)
        a.stand(KitchenProps.utensilCrock(unit: u * 1.4), kit: kit, at: 0.9, lateral: -230, radius: 60, avoid: bowlKeep)
        a.stand(KitchenProps.mugStack(unit: u * 1.3, count: 2), kit: kit, at: 0.57, lateral: 240, radius: 70,
                avoid: bowlKeep)
        a.stand(KitchenProps.jar(unit: u * 1.5, fill: a.flour, level: 0.6), kit: kit, at: 0.75, lateral: 240,
                radius: 70, avoid: bowlKeep)
        a.sunPatch(kit, at: 0.0, lateral: 0, size: 900)
        a.sunPatch(kit, at: 0.7, lateral: 0, size: 700)
        motes = a.flourMotes(kit, seed: 0xB0_71)
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        let a = BakeSaleCupArt.self
        switch trap.hazard.look {
        case BakeSaleCup.Look.spatula:
            // A big rubber spatula held blade-down in the batter.
            let e = Entity()
            kit.part(kit.roundBox, KitchenMaterial.toyPaint(a.glaze(0, 0.55)), size: [10, 70, 90], at: [0, 35, 0], in: e)
            kit.part(kit.cylinder, KitchenMaterial.wood(.light), size: [7, 220, 7], at: [0, 180, -40], in: e,
                     turn: simd_quatf(angle: -0.35, axis: [1, 0, 0]))
            KitchenProps.castsShadows(e, false)
            return e
        case BakeSaleCup.Look.scoop:
            return BakeSaleCupArt.scoopRig(kit: kit, r: Float(trap.hazard.halfWidth))
        case BakeSaleCup.Look.egg:
            let e = Entity()
            let hand = a.hand(kit: kit, grip: 0, sleeve: a.sleeves[0])
            var b = RaceBatch()
            for side: Float in [-1, 1] {
                b.add("shell", KitchenMaterial.matteFood(a.eggShell)) { g in
                    g.lathe([[0, 0], [10, 1], [13, 6], [12, 10], [11, 9], [9, 4], [0, 3]], segments: 12,
                            place: .init(at: [side * 7, 0, 0], turn: simd_quatf(angle: .pi + side * 0.5, axis: [0, 0, 1])))
                }
            }
            hand.addChild(b.entity(name: "shells"))
            hand.name = "hand"
            e.addChild(hand)
            var y = RaceBatch()
            let r = Float(trap.hazard.halfWidth)
            y.add("white", KitchenMaterial.glazedFood(KitchenPalette.chalk)) { g in
                g.sphere(radius: 1, segments: 18, rings: 6, place: .init(scale: [r, 2.4, r * 0.85]))
            }
            y.add("yolk", KitchenMaterial.glazedFood(a.yolk)) { g in
                g.sphere(radius: 1, segments: 14, rings: 7, place: .init(at: [4, 2, 2], scale: [r * 0.35, 7, r * 0.35]))
            }
            let puddle = y.entity(name: "yolk")
            e.addChild(puddle)
            return e
        case BakeSaleCup.Look.rollingEgg:
            let root = Entity()
            let spin = Entity()
            spin.name = "spin"
            var b = RaceBatch()
            a.addEgg(&b, at: .zero, h: 30, turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
            spin.addChild(b.entity(name: "egg"))
            root.addChild(spin)
            return root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        switch trap.hazard.look {
        case BakeSaleCup.Look.spatula:
            BakeSaleCupArt.sweep(object, trap: trap, phase: phase, through: through, time: time)
        case BakeSaleCup.Look.scoop:
            BakeSaleCupArt.animatePour(object, phase: phase, through: through, time: time, shake: false)
        case BakeSaleCup.Look.egg:
            if let hand = object.findEntity(named: "hand") {
                DinnerCupArt.animateHand(hand, phase: phase, through: through, time: time)
                if phase == .acting { hand.position.y += 30 }
            }
            if let yolk = object.findEntity(named: "yolk") {
                Race3DScene.setEnabled(yolk, phase == .acting)
                let grow = Float(min(1, through * 4))
                yolk.scale = [grow, 1, grow]
            }
        case BakeSaleCup.Look.rollingEgg:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 11, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    // MARK: The mixer turned up

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        let dt = Float(min(max(displayTime - (lastTime ?? displayTime), 0), 0.1))
        lastTime = displayTime
        let fast = events.isOn(BakeSaleCup.MixingBowl.turnedUp)
        let warning = !fast && events.onStep(BakeSaleCup.MixingBowl.turnedUp) != nil && time > 0
        spin += dt * (fast ? 7 : (warning ? 4 : 1.6))
        beater?.orientation = simd_quatf(angle: spin, axis: [0, 1, 0])
        if let beater, warning { beater.position.x += Float(sin(displayTime * 50)) * 0.3 }
        if let puffs {
            if puffs.isEnabled != fast { Race3DScene.setEnabled(puffs, fast) }
            if fast { puffs.scale = SIMD3(repeating: 1 + 0.06 * Float(sin(displayTime * 3))) }
        }
        if let motes { BakeSaleCupArt.driftMotes(motes, time: displayTime, stir: fast ? 2.5 : 1) }
    }
}

extension BakeSaleCupArt {
    /// A measuring scoop (steel cup on a handle) that comes down over the road and tips a heap of flour onto it.
    static func scoopRig(kit: RaceSceneKit, r: Float) -> Entity {
        let e = Entity()
        let tool = Entity()
        tool.name = "tool"
        var b = RaceBatch()
        b.add("steel", KitchenMaterial.steelBrushed) { g in
            g.lathe([[0, 0], [36, 0], [40, 4], [44, 46], [40, 46], [36, 6], [0, 6]], segments: 24, place: .init(at: [0, 0, 0]))
            g.box([110, 8, 16], corner: 3, place: .init(at: [0, 40, -90], turn: simd_quatf(angle: .pi / 2, axis: [0, 1, 0])))
        }
        b.add("flour", KitchenMaterial.matteFood(flour)) { g in
            g.sphere(radius: 1, segments: 14, rings: 6, place: .init(at: [0, 40, 0], scale: [38, 14, 38]))
        }
        tool.addChild(b.entity(name: "scoop"))
        e.addChild(tool)
        let pile = heap(r: r)
        pile.name = "heap"
        e.addChild(pile)
        return e
    }

    /// Runs `pour` on a rig built with a child "tool" and a child "heap".
    static func animatePour(_ object: Entity, phase: RaceSceneCourse.Phase, through: Double, time: Double,
                            shake: Bool) {
        guard let tool = object.findEntity(named: "tool"), let heap = object.findEntity(named: "heap") else { return }
        pour(tool: tool, heap: heap, phase: phase, through: through, time: time, shake: shake)
    }

    /// A flour sifter: a steel can with a mesh base and a crank on its side, shaken over the road.
    static func sifterRig(kit: RaceSceneKit, r: Float) -> Entity {
        let e = Entity()
        let tool = Entity()
        tool.name = "tool"
        var b = RaceBatch()
        b.add("steel", KitchenMaterial.steelBrushed) { g in
            g.lathe([[0, 6], [40, 6], [42, 0], [46, 0], [44, 70], [48, 74], [44, 76], [40, 72], [38, 10], [0, 10]],
                    segments: 28)
            g.box([8, 8, 40], place: .init(at: [0, 40, 60]))
            g.box([8, 50, 8], place: .init(at: [0, 22, 78]))
        }
        b.add("mesh", KitchenMaterial.matteFood(KitchenPalette.castIron.mixed(with: KitchenPalette.steelBrushed, amount: 0.5))) {
            $0.cylinder(radius: 38, height: 1, segments: 24, place: .init(at: [0, 5, 0]))
        }
        b.add("knob", KitchenMaterial.wood(.dark)) { $0.cylinder(radius: 6, height: 22, segments: 10, place: .init(at: [0, 0, 80])) }
        b.add("fall", KitchenMaterial.matteFood(flour)) { g in
            for k in 0..<5 {
                g.sphere(radius: 1, segments: 8, rings: 4,
                         place: .init(at: [Float(k % 2) * 10 - 5, -18 - Float(k) * 15, Float(k % 3) * 8 - 8],
                                      scale: [10, 8, 10]))
            }
        }
        tool.addChild(b.entity(name: "sifter"))
        e.addChild(tool)
        let pile = heap(r: r)
        pile.name = "heap"
        e.addChild(pile)
        return e
    }
}

// MARK: - 2. Rolling Out

/// Rolling Out: the pastry board with its floured end and the rolled-out dough (a soft lumpy edge pulled into
/// strands where it has stuck), cookie cutters, the baking sheet with cookies set out, the giant rolling pin lying
/// along the worktop with bread boards up and down it, and the knocked-over flour bag. When the baker dusts the
/// dough, flour hangs thicker in the air.
@MainActor
final class RollingOutArt: RaceSceneArt {
    private var motes: Entity?

    override func build(in kit: RaceSceneKit) {
        let a = BakeSaleCupArt.self
        let r = BakeSaleCup.RollingOut.self
        let u = a.unit
        let board = KitchenMaterial.wood(.raw)

        // The pastry board under the start: wider than the road, its edge a little darker.
        var boardRun = RaceBatch()
        for (from, to) in [(0.89, 1.0), (0.0, 0.228)] {
            a.slabs(&boardRun, "board", board, kit: kit, from: from, to: to, lateral: 0, width: 440,
                    height: Float(r.board))
        }
        kit.root.addChild(boardRun.entity(name: "pastryBoard"))

        // The dough's soft rolled edge along both sides of the road, lumpy, pulled into strands where it stuck.
        var dough = RaceBatch()
        let doughMat = KitchenMaterial.matteFood(a.dough)
        var rng = TrackRandom(seed: 0xD0_06)
        var f = r.dough.from
        while f < r.dough.to {
            for side in [-1.0, 1.0] {
                let p = kit.roadPoint(at: f, lateral: side * 76)
                let s = Float(rng.double(0.8...1.25))
                dough.add("dough", doughMat) { g in
                    g.sphere(radius: 1, segments: 10, rings: 6, place: .init(at: p + [0, 1, 0], turn: kit.roadTurn(at: f),
                                                                              scale: [16 * s, 5 * s, 9 * s]))
                }
                if rng.chance(0.22) {
                    // A strand stretched from the edge out to a lump stuck on the verge.
                    let q = kit.roadPoint(at: f + rng.double(-0.003...0.003), lateral: side * rng.double(96...118))
                    let mid = (p + q) / 2 + [0, 3, 0]
                    let dir = q - p
                    let len = simd_length(dir)
                    let ang = atan2(dir.z, dir.x)
                    dough.add("dough", doughMat) { g in
                        g.cylinder(radius: 1.6, height: len, segments: 6,
                                   place: .init(at: mid, turn: simd_quatf(angle: -ang, axis: [0, 1, 0])
                                                    * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
                        g.sphere(radius: 1, segments: 8, rings: 5, place: .init(at: q + [0, 2, 0], scale: [8, 4, 7]))
                    }
                }
            }
            f += 0.0042
        }
        // Offcuts beside the board.
        for k in 0..<5 {
            let p = a.worktop(kit, at: r.dough.from + Double(k) * 0.022, lateral: -205 - Double(k % 2) * 30)
            dough.add("dough", doughMat) { g in
                g.box([46, 4, 30], corner: 2, place: .init(at: p + [0, Float(r.board) + 2, 0],
                                                           turn: simd_quatf(angle: Float(k) * 0.9, axis: [0, 1, 0])))
            }
        }
        kit.root.addChild(dough.entity(name: "doughEdge"))

        // Cookie cutters stacked on the board, a little rolling pin and the flour shaker by the start.
        var bits = RaceBatch()
        for (k, fr) in [0.12, 0.14, 0.16].enumerated() {
            let p = a.worktop(kit, at: fr, lateral: 186) + [0, Float(r.board), 0]
            bits.add("cutter", KitchenMaterial.steelBrushed) { g in
                g.lathe([[30, 0], [31, 0], [31, 22], [33, 24], [31, 25], [29, 22], [29, 0]], segments: 24,
                        place: .init(at: p + [0, Float(k) * 2, 0]))
            }
        }
        // Cut cookies on the baking sheet, beyond the rails.
        var fc = r.sheet.from + 0.006
        var seed = 0
        while fc < r.sheet.to - 0.004 {
            for side in [-1.0, 1.0] {
                let p = a.worktop(kit, at: fc, lateral: side * 178)
                a.addCookie(&bits, at: p + [0, 0.5, 0], r: 18, seed: seed)
                seed += 1
            }
            fc += 0.009
        }
        kit.root.addChild(bits.entity(name: "bits"))
        a.stand(KitchenProps.rollingPin(unit: u * 1.3), kit: kit, at: 0.05, lateral: -230, radius: 260, turn: 0.2)

        // The giant rolling pin along the worktop, the road along its top, a handle at each end under the boards.
        let lap = kit.scene.lapLength
        let p0 = kit.scene.track.pose(atDistance: r.bridge.from * lap).position
        let p1 = kit.scene.track.pose(atDistance: r.bridge.to * lap).position
        let chord = p1 - p0
        let pinR = Float(r.pinRadius)
        let pinTurn = Race3DScene.rotation(heading: chord.angle) * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        var pin = RaceBatch()
        let mid = Race3DScene.world((p0 + p1) * 0.5, y: Float(r.pin) - pinR + Race3DScene.deckTop - 1)
        // The barrel stops just inside the bridge's ends, and the handles stay under the boards (which rise to
        // meet the barrel's top over about 350 units).
        pin.add("pin", KitchenMaterial.wood(.light)) {
            $0.cylinder(radius: pinR, height: Float(chord.length) - 10, segments: 36, place: .init(at: mid, turn: pinTurn))
        }
        let along = Race3DScene.world(chord.normalized, y: 0)
        for end: Float in [-1, 1] {
            let reach = Float(chord.length) / 2 - 5 + 30
            pin.add("handle", KitchenMaterial.wood(.dark)) {
                $0.cylinder(radius: pinR * 0.4, height: 60, segments: 20,
                            place: .init(at: mid + along * (end * reach), turn: pinTurn))
                $0.sphere(radius: pinR * 0.36, segments: 16, rings: 8,
                          place: .init(at: mid + along * (end * (reach + 32))))
            }
        }
        kit.root.addChild(pin.entity(name: "giantPin"))
        let pinShadow = KitchenAtmosphere.edgeShade(length: Float(chord.length) + 200, width: pinR * 2.6, strength: 0.3)
        pinShadow.position = Race3DScene.world((p0 + p1) * 0.5, y: 0.3)
        pinShadow.orientation = Race3DScene.rotation(heading: chord.angle)
        kit.root.addChild(pinShadow)

        // The knocked-over flour bag and its spill.
        do {
            let bag = Entity()
            let paper = KitchenMaterial.matteFood(HexColor(0xE9DCC6))
            kit.part(kit.box, paper, size: [200, 120, 150], at: [0, 60, 0], in: bag)
            kit.part(kit.box, KitchenMaterial.matteFood(a.glaze(0, 0.35)), size: [204, 34, 152], at: [0, 70, 0], in: bag)
            a.stand(bag, kit: kit, at: 0.79, lateral: -250, radius: 110, turn: -0.4)
        }
        var spill = RaceBatch()
        var rs = TrackRandom(seed: 0x5_9111)
        spill.add("drift", KitchenMaterial.matteFood(a.flour)) { g in
            var fr = r.spill.from
            while fr < r.spill.to {
                for side in [-1.0, 1.0] {
                    let rr = Float(rs.double(18...40))
                    g.sphere(radius: 1, segments: 12, rings: 6,
                             place: .init(at: a.worktop(kit, at: fr, lateral: side * rs.double(100...128))
                                            + [0, Race3DScene.deckTop - 2, 0],
                                          scale: [rr, rr * 0.25, rr * 0.8]))
                }
                fr += 0.007
            }
        }
        kit.root.addChild(spill.entity(name: "spill"))

        // Bread bin, canisters and a stack of bowls round the worktop.
        a.stand(KitchenProps.breadLoaf(unit: u * 1.6), kit: kit, at: 0.45, lateral: -240, radius: 120, turn: 0.6)
        a.stand(KitchenProps.canister(unit: u * 1.6, tint: a.glaze(2, 0.6)), kit: kit, at: 0.3, lateral: -230, radius: 70)
        a.stand(KitchenProps.canister(unit: u * 1.3, tint: a.glaze(3, 0.6)), kit: kit, at: 0.32, lateral: -250, radius: 60)
        a.stand(KitchenProps.plateStack(unit: u * 1.2, count: 3), kit: kit, at: 0.6, lateral: -240, radius: 110)
        a.stand(KitchenProps.jar(unit: u * 1.5, fill: KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.4), level: 0.5),
                kit: kit, at: 0.92, lateral: -250, radius: 70)
        a.sunPatch(kit, at: 0.1, lateral: 0, size: 900)
        a.sunPatch(kit, at: 0.6, lateral: 0, size: 800)
        motes = a.flourMotes(kit, seed: 0xB0_72)
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        let a = BakeSaleCupArt.self
        switch trap.hazard.look {
        case BakeSaleCup.Look.cutter:
            // A round cookie cutter with a rolled top edge, pressed down by a hand.
            let e = a.hand(kit: kit, grip: 30, sleeve: a.sleeves[1])
            var b = RaceBatch()
            let rr = Float(trap.hazard.halfWidth)
            b.add("cutter", KitchenMaterial.steelBrushed) {
                $0.lathe([[rr, 0], [rr + 1.5, 0], [rr + 1.5, 26], [rr + 4, 28], [rr + 1, 30], [rr - 1, 26], [rr - 1, 0]],
                         segments: 28)
            }
            e.addChild(b.entity(name: "cutter"))
            return e
        case BakeSaleCup.Look.pin:
            let root = Entity()
            let spin = Entity()
            spin.name = "spin"
            var b = RaceBatch()
            let lie = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            b.add("pin", KitchenMaterial.wood(.light)) { $0.cylinder(radius: 16, height: 70, segments: 18, place: .init(turn: lie)) }
            b.add("handle", KitchenMaterial.wood(.dark)) { g in
                for side: Float in [-1, 1] {
                    g.cylinder(radius: 7, height: 26, segments: 10, place: .init(at: [side * 48, 0, 0], turn: lie))
                }
            }
            spin.addChild(b.entity(name: "smallPin"))
            root.addChild(spin)
            return root
        case BakeSaleCup.Look.sifter:
            return a.sifterRig(kit: kit, r: Float(trap.hazard.halfWidth))
        case BakeSaleCup.Look.cookie:
            return a.handWithCookie(kit: kit, sleeve: a.sleeves[2])
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        switch trap.hazard.look {
        case BakeSaleCup.Look.cutter, BakeSaleCup.Look.cookie:
            DinnerCupArt.animateHand(object, phase: phase, through: through, time: time)
        case BakeSaleCup.Look.pin:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 16, phase: phase, through: through, time: time)
        case BakeSaleCup.Look.sifter:
            BakeSaleCupArt.animatePour(object, phase: phase, through: through, time: time, shake: true)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        guard let motes else { return }
        let dusted = events.isOn(BakeSaleCup.RollingOut.dusted)
        BakeSaleCupArt.driftMotes(motes, time: displayTime, stir: dusted ? 2 : 1)
        let s: Float = dusted ? 1.25 : 1
        if motes.scale.x != s { motes.scale = [1, s, 1] }
    }
}

// MARK: - 3. Into the Oven

/// Into the Oven: the cupcake tin with risen cupcakes in its outer cups, the cake board, an iced layer cake and a
/// bowl of icing by the piped road, the kitchen timer, a rack of cupcakes cooling, and the oven: its open door
/// flat beside the road with the rack pulled out over it, the warm glow inside. When the timer goes it shakes and
/// rings, and the oven glows hotter.
@MainActor
final class IntoTheOvenArt: RaceSceneArt {
    private var timer: Entity?
    private var hotGlow: Entity?
    private var motes: Entity?

    override func build(in kit: RaceSceneKit) {
        let a = BakeSaleCupArt.self
        let o = BakeSaleCup.IntoTheOven.self
        let u = a.unit

        // The cupcake tin: a dark tray under the road, its outer cups full of risen cupcakes.
        let tin = KitchenMaterial.enamel(tint: KitchenPalette.castIron.mixed(with: KitchenPalette.steelBrushed, amount: 0.35))
        var cakes = RaceBatch()
        a.slabs(&cakes, "tin", tin, kit: kit, from: o.tin.from, to: o.gap.from, lateral: 0, width: 330,
                height: Float(o.tinTop) - 1)
        for k in 0..<o.cups {
            let f = o.tin.from + 0.008 + (Double(k) + 0.5) * o.cupPitch
            for side in [-1.0, 1.0] {
                let p = a.worktop(kit, at: f, lateral: side * 122) + [0, Float(o.tinTop) - 18, 0]
                a.addCupcake(&cakes, at: p, r: 32, icing: a.glaze(k + Int(side + 1), 0.35))
            }
        }
        // The cake board landing, and the iced layer cake on its stand by the icing.
        a.slabs(&cakes, "cakeBoard", KitchenMaterial.ceramic(tint: KitchenPalette.cardStock), kit: kit, from: o.gap.to,
                to: o.icing.to + 0.01, lateral: 0, width: 300, height: Float(o.cakeBoard) - 1)
        do {
            let cake = Entity()
            var b = RaceBatch()
            b.add("stand", KitchenMaterial.ceramic(tint: a.glaze(1, 0.6))) { g in
                g.lathe([[0, 0], [60, 0], [62, 4], [30, 10], [24, 60], [120, 66], [124, 72], [0, 72]], segments: 36)
            }
            b.add("sponge", KitchenMaterial.matteFood(a.cake)) { $0.cylinder(radius: 105, height: 110, segments: 36, place: .init(at: [0, 128, 0])) }
            b.add("icing", KitchenMaterial.glazedFood(a.glaze(2, 0.5))) { g in
                g.cylinder(radius: 108, height: 14, segments: 36, place: .init(at: [0, 186, 0]))
                for k in 0..<14 {
                    let ang = Float(k) / 14 * 2 * .pi
                    g.sphere(radius: 1, segments: 8, rings: 5,
                             place: .init(at: [cos(ang) * 106, 172 - Float(k % 3) * 9, sin(ang) * 106],
                                          scale: [8, 18 + Float(k % 3) * 6, 8]))
                }
            }
            cake.addChild(b.entity(name: "layerCake"))
            a.stand(cake, kit: kit, at: 0.2, lateral: -280, radius: 130)
        }
        if let bowl = a.stand(KitchenProps.bowl(unit: u * 1.8, tint: a.glaze(3, 0.6)), kit: kit, at: 0.26,
                              lateral: -250, radius: 100) {
            cakes.add("icingTop", KitchenMaterial.glazedFood(a.icing)) {
                $0.cylinder(radius: 6.6 * u * 1.8, height: 2, segments: 24, place: .init(at: bowl.position + [0, 5.5 * u * 1.8, 0]))
            }
        }
        kit.root.addChild(cakes.entity(name: "cakes"))

        // The kitchen timer on the worktop (it shakes and rings when the timer goes).
        let t = Entity()
        let body = Entity()
        kit.part(kit.sphere, KitchenMaterial.enamel(tint: KitchenPalette.cardStock), size: [46, 40, 46], at: [0, 40, 0], in: body)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(a.glaze(0, 0.3)), size: [44, 8, 44], at: [0, 58, 0], in: body)
        kit.part(kit.box, KitchenMaterial.matteFood(KitchenPalette.castIron), size: [4, 6, 30], at: [0, 64, 0], in: body)
        t.addChild(body)
        if a.stand(t, kit: kit, at: 0.33, lateral: -230, radius: 60) != nil { timer = body }

        // A wire rack of cupcakes cooling.
        do {
            var b = RaceBatch()
            let rack = Entity()
            b.add("rackWire", KitchenMaterial.steel) { g in
                for k in -6...6 { g.box([2, 2, 280], place: .init(at: [Float(k) * 20, 30, 0])) }
                for k in -6...6 { g.box([260, 2, 2], place: .init(at: [0, 29, Float(k) * 20])) }
                for x: Float in [-120, 120] { for z: Float in [-130, 130] { g.box([4, 30, 4], place: .init(at: [x, 15, z])) } }
            }
            for x in stride(from: -90 as Float, through: 90, by: 60) {
                for z in stride(from: -100 as Float, through: 100, by: 66) {
                    a.addCupcake(&b, at: [x, 31, z], r: 22, icing: a.glaze(Int(x + z) / 60, 0.45))
                }
            }
            rack.addChild(b.entity(name: "coolingRack"))
            a.stand(rack, kit: kit, at: 0.42, lateral: -260, radius: 150)
        }

        // The oven, on the left of the door: its front with the mouth open toward the road, the glow inside.
        buildOven(kit)

        // Oven gloves and a stack of cake tins beyond the oven.
        a.stand(KitchenProps.plateStack(unit: u * 1.3, count: 4, tint: KitchenPalette.steelBrushed), kit: kit, at: 0.7,
                lateral: -240, radius: 110)
        a.stand(KitchenProps.utensilCrock(unit: u * 1.4), kit: kit, at: 0.8, lateral: -230, radius: 60)
        a.stand(KitchenProps.canister(unit: u * 1.6, tint: a.glaze(0, 0.6)), kit: kit, at: 0.95, lateral: -230, radius: 70)
        a.sunPatch(kit, at: 0.05, lateral: 0, size: 900)
        motes = a.flourMotes(kit, count: 180, seed: 0xB0_73)
    }

    /// The oven beside the door: a cream enamel body standing on the left of the road, as long as the door, its
    /// mouth (a dark inside with two racks and a warm glow at the back) facing the road over the door, a control
    /// panel with knobs along its top.
    private func buildOven(_ kit: RaceSceneKit) {
        let o = BakeSaleCup.IntoTheOven.self
        let lap = kit.scene.lapLength
        let p0 = kit.scene.track.pose(atDistance: o.door.from * lap).position
        let p1 = kit.scene.track.pose(atDistance: o.door.to * lap).position
        let chord = p1 - p0
        let length = Float(chord.length)
        let turn = Race3DScene.rotation(heading: chord.angle)
        let left = Race3DScene.world(chord.normalized.perpendicular * -1, y: 0)
        let mid = Race3DScene.world((p0 + p1) * 0.5, y: 0)
        let front: Float = 76, depth: Float = 360, height: Float = 470
        let body = mid + left * (front + depth / 2)
        var b = RaceBatch()
        let enamel = KitchenMaterial.enamel(tint: KitchenPalette.cardStock.mixed(with: KitchenPalette.linen, amount: 0.4))
        let mouthLow: Float = 30, mouthHigh: Float = 330
        b.add("ovenEnamel", enamel) { g in
            // Below and above the mouth, and the two cheeks at its ends.
            g.box([length + 80, mouthLow, depth], corner: 6, place: .init(at: body + [0, mouthLow / 2, 0], turn: turn))
            g.box([length + 80, height - mouthHigh, depth], corner: 10,
                  place: .init(at: body + [0, (height + mouthHigh) / 2, 0], turn: turn))
            for end: Float in [-1, 1] {
                g.box([60, mouthHigh - mouthLow, depth], place: .init(at: body + turn.act([end * (length / 2 + 10), 0, 0])
                                                                          + [0, (mouthHigh + mouthLow) / 2, 0], turn: turn))
            }
        }
        b.add("ovenInside", KitchenMaterial.matteFood(KitchenPalette.castIron.mixed(with: KitchenPalette.chocolate, amount: 0.3))) { g in
            g.box([length - 20, mouthHigh - mouthLow, 10],
                  place: .init(at: body + left * (depth / 2 - 30) + [0, (mouthHigh + mouthLow) / 2, 0], turn: turn))
            g.box([length - 20, 6, depth - 40], place: .init(at: body + [0, mouthLow + 2, 0], turn: turn))
        }
        b.add("ovenRack", KitchenMaterial.steel) { g in
            for y: Float in [130, 230] {
                for k in stride(from: -length / 2 + 30, through: length / 2 - 30, by: 22) {
                    g.box([2, 2, depth - 60], place: .init(at: body + turn.act([k, 0, 0]) + [0, y, 0], turn: turn))
                }
            }
        }
        // The control panel: a steel strip and a row of knobs facing the road.
        b.add("panel", KitchenMaterial.steelBrushed) {
            $0.box([length + 80, 70, 6], place: .init(at: body - left * (depth / 2 + 2) + [0, height - 50, 0], turn: turn))
        }
        b.add("ovenKnob", KitchenMaterial.toyPaint(KitchenPalette.castIron.mixed(with: KitchenPalette.chalk, amount: 0.25))) { g in
            for k in 0..<5 {
                let x = (Float(k) - 2) * (length / 6)
                g.cylinder(radius: 18, height: 14, segments: 16,
                           place: .init(at: body - left * (depth / 2 + 10) + turn.act([x, 0, 0]) + [0, height - 50, 0],
                                        turn: turn * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
        }
        // The door's handle along its far edge, under the road's right side.
        b.add("doorHandle", KitchenMaterial.steel) {
            $0.box([length * 0.7, 8, 8], corner: 3,
                   place: .init(at: mid - left * 84 + [0, Float(o.doorTop) - 6, 0], turn: turn))
        }
        kit.root.addChild(b.entity(name: "oven"))
        let ovenShadow = KitchenAtmosphere.edgeShade(length: length + 160, width: depth + 80, strength: 0.3)
        ovenShadow.position = body + [0, 0.3, 0]
        ovenShadow.orientation = turn
        kit.root.addChild(ovenShadow)
        // The warm glow at the back of the oven, and a hotter one for when the timer's gone.
        let glowAt = body + left * (depth / 2 - 38) + [0, (mouthHigh + mouthLow) / 2, 0]
        for hot in [false, true] {
            let plane = ModelEntity(mesh: .generatePlane(width: length - 40, height: mouthHigh - mouthLow - 20),
                                    materials: [KitchenMaterial.unlit(hot ? HexColor(0xFFB070) : HexColor(0xE9A066),
                                                                      opacity: hot ? 0.9 : 0.6)])
            plane.position = glowAt - left * (hot ? 2 : 0)
            // A plane faces +Z, which `turn` points to the road's side (its right).
            plane.orientation = turn
            plane.components.set(DynamicLightShadowComponent(castsShadow: false))
            kit.root.addChild(plane)
            if hot {
                hotGlow = plane
                Race3DScene.setEnabled(plane, false)
            }
        }
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case BakeSaleCup.Look.piping:
            // A piping bag held point-down at a slant, its steel nozzle at the road, a line of icing behind it.
            let e = Entity()
            var b = RaceBatch()
            let slant = simd_quatf(angle: 0.5, axis: [1, 0, 0])
            b.add("bag", KitchenMaterial.matteFood(KitchenPalette.cardStock)) {
                $0.lathe([[0, 0], [8, 6], [40, 90], [44, 110], [30, 124], [0, 128]], segments: 18,
                         place: .init(at: [0, 10, -20], turn: slant))
            }
            b.add("nozzle", KitchenMaterial.steelBrushed) {
                $0.lathe([[0, 0], [3, 0], [8, 14], [0, 14]], segments: 12, place: .init(at: [0, 2, -8], turn: slant))
            }
            e.addChild(b.entity(name: "pipingBag"))
            return e
        case BakeSaleCup.Look.mitt:
            // An oven mitt, quilted, holding the edge of a tray.
            let e = Entity()
            var b = RaceBatch()
            let mitt = KitchenPalette.tomato.mixed(with: KitchenPalette.linen, amount: 0.45)
            b.add("mitt", KitchenMaterial.matteFood(mitt)) { g in
                g.box([56, 40, 70], corner: 18, place: .init(at: [0, 26, -10]))
                g.box([18, 30, 26], corner: 8, place: .init(at: [-30, 20, 8], turn: simd_quatf(angle: 0.5, axis: [0, 0, 1])))
                g.cylinder(radius: 30, height: 120, segments: 16, place: .init(at: [0, 100, -60],
                                                                            turn: simd_quatf(angle: -0.55, axis: [1, 0, 0])))
            }
            b.add("quilt", KitchenMaterial.matteFood(mitt.mixed(with: KitchenPalette.contact, amount: 0.25))) { g in
                for k in -1...1 { g.box([58, 2, 2], place: .init(at: [0, 46, Float(k) * 20 - 10])) }
            }
            b.add("tray", KitchenMaterial.steelBrushed) { $0.box([110, 4, 70], corner: 2, place: .init(at: [0, 3, 24])) }
            e.addChild(b.entity(name: "mitt"))
            KitchenProps.castsShadows(e, false)
            return e
        case BakeSaleCup.Look.heat:
            // Hot air rolling out of the oven: soft warm billows.
            let e = Entity()
            var b = RaceBatch()
            b.add("heat", KitchenMaterial.unlit(HexColor(0xFFC890), opacity: 0.32)) { g in
                for k in 0..<4 {
                    let x = (Float(k) - 1.5) * 18
                    g.sphere(radius: 1, segments: 12, rings: 7,
                             place: .init(at: [x, 26 + Float(k % 2) * 10, 0], scale: [26, 22, 30]))
                }
            }
            e.addChild(b.entity(name: "heat"))
            return e
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        switch trap.hazard.look {
        case BakeSaleCup.Look.piping:
            BakeSaleCupArt.sweep(object, trap: trap, phase: phase, through: through, time: time, high: 160)
        case BakeSaleCup.Look.mitt:
            DinnerCupArt.animateHand(object, phase: phase, through: through, time: time)
        case BakeSaleCup.Look.heat:
            BakeSaleCupArt.sweep(object, trap: trap, phase: phase, through: through, time: time, high: 0)
            let swell = Float(phase == .acting ? 1 + through : (phase == .warning ? 0.4 + 0.6 * through : 0.4))
            object.scale = [swell, swell, swell]
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        let timerOn = events.onStep(BakeSaleCup.IntoTheOven.timer)
        let ringing = timerOn != nil && time > 0 && !events.isOn(BakeSaleCup.IntoTheOven.timer)
        let hot = events.isOn(BakeSaleCup.IntoTheOven.timer)
        if let timer {
            timer.orientation = ringing ? simd_quatf(angle: Float(sin(displayTime * 45)) * 0.12, axis: [0, 0, 1])
                : simd_quatf(angle: 0, axis: [0, 0, 1])
            timer.position.y = ringing ? abs(Float(sin(displayTime * 22))) * 4 : 0
        }
        if let hotGlow {
            if hotGlow.isEnabled != hot { Race3DScene.setEnabled(hotGlow, hot) }
            if hot { hotGlow.scale = SIMD3(repeating: 1 + 0.02 * Float(sin(displayTime * 4))) }
        }
        if let motes { BakeSaleCupArt.driftMotes(motes, time: displayTime) }
    }
}

// MARK: - 4. Sale Table

/// Sale Table: trays of cupcakes, cookies and traybake along the table, each with its price card, the cash tin,
/// bunting over the back of the table, the tipped sprinkles jar, the glazed ring cake, the cake stand the road
/// climbs, the traybake on the tray, cookies cooling on the racks, and the long bread board over two cake tins.
@MainActor
final class SaleTableArt: RaceSceneArt {
    private var motes: Entity?
    private var spread: Entity?

    override func build(in kit: RaceSceneKit) {
        let a = BakeSaleCupArt.self
        let t = BakeSaleCup.SaleTable.self
        let u = a.unit

        // Trays of bakes along the table, each with a price card in front of it.
        var bakes = RaceBatch()
        let trayMat = KitchenMaterial.enamel(tint: KitchenPalette.cardStock)
        let spots: [(Double, Double)] = [(0.0, -230), (0.0, 230), (0.16, -230), (0.2, 240), (0.25, -240),
                                         (0.4, -240), (0.47, -230), (0.5, 230), (0.74, -240), (0.85, -250),
                                         (0.93, -240), (0.93, 240), (0.46, 230)]
        for (k, (f, wanted)) in spots.enumerated() {
            let lat = a.beside(kit, wanted, radius: 120)
            guard a.isClear(kit, at: f, lateral: lat, radius: 120) else { continue }
            let centre = a.worktop(kit, at: f, lateral: lat)
            let turn = kit.roadTurn(at: f)
            bakes.add("tray", trayMat) { $0.box([200, 8, 140], corner: 4, place: .init(at: centre + [0, 4, 0], turn: turn)) }
            bakes.add("trayRim", KitchenMaterial.steelBrushed) { g in
                for side: Float in [-1, 1] {
                    g.box([204, 10, 4], place: .init(at: centre + turn.act([0, 8, side * 70]), turn: turn))
                    g.box([4, 10, 144], place: .init(at: centre + turn.act([side * 100, 8, 0]), turn: turn))
                }
            }
            switch k % 4 {
            case 0:
                for x in [-60, 0, 60] as [Float] {
                    for z in [-34, 34] as [Float] {
                        a.addCupcake(&bakes, at: centre + turn.act([x, 8, z]), r: 22, icing: a.glaze(k + Int(x + z), 0.4))
                    }
                }
            case 1:
                for x in [-66, -22, 22, 66] as [Float] {
                    for z in [-36, 36] as [Float] {
                        a.addCookie(&bakes, at: centre + turn.act([x, 8, z]), r: 18, seed: k * 10 + Int(x))
                    }
                }
            case 2:
                bakes.add("traybake", KitchenMaterial.matteFood(KitchenPalette.chocolate.mixed(with: KitchenPalette.cookie, amount: 0.35))) { g in
                    for x in [-60, -20, 20, 60] as [Float] {
                        for z in [-30, 30] as [Float] {
                            g.box([36, 22, 52], corner: 2, place: .init(at: centre + turn.act([x, 19, z]), turn: turn))
                        }
                    }
                }
                bakes.add("traybakeTop", KitchenMaterial.glazedFood(a.icing)) { g in
                    for x in [-60, -20, 20, 60] as [Float] {
                        for z in [-30, 30] as [Float] {
                            g.box([36, 3, 52], place: .init(at: centre + turn.act([x, 31, z]), turn: turn))
                        }
                    }
                }
            default:
                bakes.add("loaf", KitchenMaterial.matteFood(KitchenPalette.crust)) {
                    $0.box([150, 60, 80], corner: 24, place: .init(at: centre + [0, 38, 0], turn: turn))
                }
                bakes.add("loafTop", KitchenMaterial.glazedFood(a.icing)) {
                    $0.box([140, 8, 70], corner: 4, place: .init(at: centre + [0, 66, 0], turn: turn))
                }
            }
            // The price card, between the tray and the road.
            let toward: Float = lat < 0 ? 1 : -1
            a.addPriceCard(&bakes, at: centre + turn.act([0, 0, toward * 92]), turn: turn,
                           colour: a.glaze(k, 0.25))
        }

        // The cash tin by the start, a few coins beside it.
        if a.isClear(kit, at: 0.96, lateral: a.beside(kit, 250, radius: 80), radius: 80) {
            let c = a.worktop(kit, at: 0.96, lateral: a.beside(kit, 250, radius: 80))
            let turn = kit.roadTurn(at: 0.96)
            bakes.add("tin", KitchenMaterial.enamel(tint: a.glaze(1, 0.5))) { $0.box([120, 50, 80], corner: 6, place: .init(at: c + [0, 25, 0], turn: turn)) }
            bakes.add("coin", KitchenMaterial.steel) { g in
                for k in 0..<5 {
                    g.cylinder(radius: 9, height: 2, segments: 14,
                               place: .init(at: c + turn.act([-80 + Float(k) * 6, 1 + Float(k) * 2.2, 50])))
                }
            }
        }

        // The tipped sprinkles jar and a scatter of sprinkles beside the road.
        var rng = TrackRandom(seed: 0x5_9A1E)
        do {
            let jar = KitchenProps.jar(unit: u * 1.6, fill: a.glaze(2, 0.3), level: 0.5)
            jar.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            jar.position = [-50, 6 * u * 1.6, 0]
            let holder = Entity()
            holder.addChild(jar)
            a.stand(holder, kit: kit, at: 0.07, lateral: -240, radius: 90)
        }
        for range in [t.sprinkles] {
            var f = range.from
            while f < range.to {
                for side in [-1.0, 1.0] {
                    let p = a.worktop(kit, at: f, lateral: side * rng.double(76...136)) + [0, Race3DScene.deckTop, 0]
                    let c = BakeSaleSurfaces.sprinkleColours[rng.int(0...(BakeSaleSurfaces.sprinkleColours.count - 1))]
                    bakes.add("sprinkle-\(c.rgb)", KitchenMaterial.glazedFood(c)) {
                        $0.box([7, 2.2, 2.2], place: .init(at: p, turn: simd_quatf(angle: Float(rng.double(0...3.1)), axis: [0, 1, 0])))
                    }
                }
                f += 0.0016
            }
        }

        // The glazed ring cake by the glaze, its icing running toward the road.
        if a.isClear(kit, at: 0.33, lateral: a.beside(kit, -240, radius: 130), radius: 130) {
            let c = a.worktop(kit, at: 0.33, lateral: a.beside(kit, -240, radius: 130))
            bakes.add("plate", KitchenMaterial.ceramic()) {
                $0.lathe([[0, 0], [110, 0], [120, 6], [124, 9], [118, 9], [100, 4], [0, 4]], segments: 36, place: .init(at: c))
            }
            bakes.add("ring", KitchenMaterial.matteFood(a.cake)) {
                $0.torus(major: 62, minor: 34, segments: 32, sides: 12,
                         place: .init(at: c + [0, 34, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]), scale: [1, 1, 1.1]))
            }
            bakes.add("glaze", KitchenMaterial.glazedFood(a.icing)) { g in
                g.torus(major: 62, minor: 30, sweep: .pi * 2, segments: 32, sides: 12,
                        place: .init(at: c + [0, 46, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]), scale: [1.02, 1.02, 0.7]))
                for k in 0..<12 {
                    let ang = Float(k) / 12 * 2 * .pi
                    g.sphere(radius: 1, segments: 8, rings: 5,
                             place: .init(at: c + [cos(ang) * 92, 30 - Float(k % 3) * 6, sin(ang) * 92],
                                          scale: [7, 14 + Float(k % 3) * 5, 7]))
                }
            }
        }

        // The cake stand the road climbs: its plate under the top of the ramp and a stem down to the table.
        let standAt = t.stand.from + 0.034
        let sc = a.worktop(kit, at: standAt, lateral: 0)
        let top = Float(t.standTop) + Race3DScene.deckTop
        bakes.add("cakeStand", KitchenMaterial.ceramic(tint: a.glaze(3, 0.6))) {
            $0.lathe([[0, 0], [60, 0], [62, 5], [30, 12], [22, top - 14], [86, top - 8], [92, top - 3], [0, top - 3]],
                     segments: 40, place: .init(at: sc))
        }
        // The traybake slices along the tray, beyond its lip.
        var f = t.gap.to + 0.006
        while f < t.tray.to - 0.004 {
            for side in [-1.0, 1.0] {
                let p = a.worktop(kit, at: f, lateral: side * 182)
                let turn = kit.roadTurn(at: f)
                bakes.add("traybake", KitchenMaterial.matteFood(KitchenPalette.chocolate.mixed(with: KitchenPalette.cookie, amount: 0.35))) {
                    $0.box([40, 22, 46], corner: 2, place: .init(at: p + [0, 11, 0], turn: turn))
                }
                bakes.add("traybakeTop", KitchenMaterial.glazedFood(a.icing)) {
                    $0.box([40, 3, 46], place: .init(at: p + [0, 23, 0], turn: turn))
                }
            }
            f += 0.0085
        }
        // The racks' legs, and a second rack of cookies cooling beside them.
        f = t.tray.to + 0.004
        while f < t.racks.to {
            for side in [-1.0, 1.0] {
                let p = kit.roadPoint(at: f, lateral: side * 66)
                bakes.add("rackLeg", KitchenMaterial.steelBrushed) { g in
                    g.box([4, p.y, 4], place: .init(at: [p.x, p.y / 2, p.z]))
                }
            }
            f += 0.02
        }
        f = t.racks.from + 0.006
        while f < t.racks.to - 0.004 {
            for side in [-1.0, 1.0] where a.isClear(kit, at: f, lateral: side * 180, radius: 22) {
                a.addCookie(&bakes, at: a.worktop(kit, at: f, lateral: side * 180) + [0, 1, 0], r: 20, seed: Int(f * 1000))
            }
            f += 0.008
        }
        // The two cake tins under the long bread board.
        for at in [t.home.from + 0.012, t.home.to - 0.012] {
            let p = a.worktop(kit, at: at, lateral: 0)
            bakes.add("cakeTin", KitchenMaterial.steelBrushed) {
                $0.cylinder(radius: 80, height: Float(t.boardTop), segments: 32, place: .init(at: p + [0, Float(t.boardTop) / 2, 0]))
            }
        }
        kit.root.addChild(bakes.entity(name: "bakes"))

        // Bunting over the back of the table: muted cloth flags on a cord between two poles.
        buildBunting(kit)

        // The sprinkles spread down the home straight once the rush comes (hidden till then).
        var s = RaceBatch()
        var r2 = TrackRandom(seed: 0x5_9A20)
        var g = t.home.from
        while g < t.home.to {
            let p = kit.roadPoint(at: g, lateral: r2.double(-60...60), up: 0.6)
            let c = BakeSaleSurfaces.sprinkleColours[r2.int(0...(BakeSaleSurfaces.sprinkleColours.count - 1))]
            s.add("sprinkle-\(c.rgb)", KitchenMaterial.glazedFood(c)) {
                $0.box([7, 2.2, 2.2], place: .init(at: p, turn: simd_quatf(angle: Float(r2.double(0...3.1)), axis: [0, 1, 0])))
            }
            g += 0.0012
        }
        let spreadEntity = s.entity(name: "spread")
        Race3DScene.setEnabled(spreadEntity, false)
        kit.root.addChild(spreadEntity)
        spread = spreadEntity
        a.sunPatch(kit, at: 0.02, lateral: 0, size: 900)
        a.sunPatch(kit, at: 0.6, lateral: 0, size: 900)
        motes = a.flourMotes(kit, count: 140, seed: 0xB0_74)
    }

    /// Bunting along the outside of the top straight: two poles, a cord sagging between them and cloth flags
    /// hanging from it.
    private func buildBunting(_ kit: RaceSceneKit) {
        let a = BakeSaleCupArt.self
        let from = 0.93, to = 0.12
        let p0 = a.worktop(kit, at: from, lateral: -330), p1 = a.worktop(kit, at: to, lateral: -330)
        guard a.isClear(kit, at: from, lateral: -330, radius: 20), a.isClear(kit, at: to, lateral: -330, radius: 20) else { return }
        var b = RaceBatch()
        let height: Float = 300
        b.add("pole", KitchenMaterial.wood(.dark)) { g in
            for p in [p0, p1] { g.cylinder(radius: 5, height: height, segments: 10, place: .init(at: p + [0, height / 2, 0])) }
        }
        let flags = 16
        let span = p1 - p0
        func cord(_ t: Float) -> SIMD3<Float> { p0 + span * t + [0, height - 10 - 60 * 4 * t * (1 - t), 0] }
        for k in 0..<flags {
            let t0 = (Float(k) + 0.15) / Float(flags), t1 = (Float(k) + 0.85) / Float(flags)
            let a0 = cord(t0), a1 = cord(t1), tip = (a0 + a1) / 2 + [0, -40, 0]
            let colour = BakeSaleCupArt.glaze(k, 0.3)
            b.add("flag-\(colour.rgb)", KitchenMaterial.matteFood(colour)) { g in
                let normal = simd_normalize(simd_cross(a1 - a0, tip - a0))
                g.append([a0, a1, tip], [normal, normal, normal], [[0, 0], [1, 0], [0.5, 1]], [0, 1, 2])
                g.append([a0, tip, a1], [-normal, -normal, -normal], [[0, 0], [0.5, 1], [1, 0]], [0, 1, 2])
            }
        }
        b.add("cord", KitchenMaterial.matteFood(KitchenPalette.chalk)) { g in
            for k in 0..<24 {
                let c0 = cord(Float(k) / 24), c1 = cord(Float(k + 1) / 24)
                let d = c1 - c0
                g.box([simd_length(d), 1.6, 1.6],
                      place: .init(at: (c0 + c1) / 2, turn: simd_quatf(from: [1, 0, 0], to: simd_normalize(d))))
            }
        }
        kit.root.addChild(b.entity(name: "bunting"))
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        let a = BakeSaleCupArt.self
        switch trap.hazard.look {
        case BakeSaleCup.Look.hand:
            return a.handWithCupcake(kit: kit, sleeve: a.sleeves[Int(trap.hazard.at * 10) % a.sleeves.count])
        case BakeSaleCup.Look.knife:
            // A cake knife coming down across the road, its blade on edge.
            let e = Entity()
            var b = RaceBatch()
            let w = Float(trap.hazard.halfWidth)
            b.add("blade", KitchenMaterial.steel) { $0.box([3, 36, w * 2 + 20], corner: 1, place: .init(at: [0, 18, 0])) }
            b.add("knifeHandle", KitchenMaterial.wood(.dark)) { $0.box([10, 18, 80], corner: 5, place: .init(at: [0, 28, -w - 50])) }
            e.addChild(b.entity(name: "knife"))
            KitchenProps.castsShadows(e, false)
            return e
        case BakeSaleCup.Look.purse:
            let e = Entity()
            var b = RaceBatch()
            let leather = HexColor(0x8C6A5A)
            b.add("purse", KitchenMaterial.matteFood(leather)) {
                $0.box([Float(trap.hazard.halfLength) * 1.8, 60, 110], corner: 18, place: .init(at: [0, 30, 0]))
            }
            b.add("purseStrap", KitchenMaterial.matteFood(leather.mixed(with: KitchenPalette.contact, amount: 0.3))) {
                $0.torus(major: 40, minor: 4, sweep: .pi, segments: 16, sides: 6, place: .init(at: [0, 60, 0]))
            }
            b.add("clasp", KitchenMaterial.steel) { $0.box([20, 10, 4], corner: 2, place: .init(at: [0, 50, 56])) }
            e.addChild(b.entity(name: "purse"))
            KitchenProps.castsShadows(e, false)
            return e
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        switch trap.hazard.look {
        case BakeSaleCup.Look.hand, BakeSaleCup.Look.purse, BakeSaleCup.Look.knife:
            DinnerCupArt.animateHand(object, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        let rush = events.isOn(BakeSaleCup.SaleTable.rush)
        if let spread, spread.isEnabled != rush { Race3DScene.setEnabled(spread, rush) }
        if let motes { BakeSaleCupArt.driftMotes(motes, time: displayTime) }
    }
}
#endif
