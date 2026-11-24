#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// The Midnight Snack Cup's 3D art (`RaceSceneArt` subclasses), by each scene's `art` key.
@MainActor
enum MidnightSnackCupArt {
    static let arts: [String: RaceSceneArt.Type] = [
        MidnightSnackCup.FridgeDoor.art: FridgeDoorArt.self,
        MidnightSnackCup.FreezerDrawer.art: FreezerDrawerArt.self,
        MidnightSnackCup.PantryShelf.art: PantryShelfArt.self,
        MidnightSnackCup.KitchenCounter.art: KitchenCounterArt.self,
    ]
}

// MARK: - The kitchen at night

/// What every Midnight Snack Cup scene shares: the kitchen at night and the pieces its scenes are built from.
///
/// The night is a mood, never darkness (3D scenes never go dark): the lighting rig is relit for night by the world
/// (`KitchenLighting.Mood.night`: a cool moonlit key, a warm fill from the under-cabinet lights), and here the warm
/// day backdrop and haze are swapped for a night-blue dome and a cool haze, the window shows the night sky with the
/// moon, the window's pool of light on the worktop turns to moonlight, and every wall cabinet gets a warm strip
/// light under it with a warm pool on the worktop below. Each scene adds its own glowing light sources (the open
/// fridge, the freezer's light, the hall light in the pantry, the night-light and the oven clock), each with a lit
/// pool round it, so there is always something bright near the road.
///
/// Sizes: kitchen-kit props are in centimetres times `unit` (6 scene units a centimetre, the room's own scale).
/// Everything is static, merged per material where it can be (`RaceBatch`) and casts no shadow, except where a
/// hazard moves.
@MainActor
enum MidnightKit {
    /// Scene units per centimetre for kitchen-kit props.
    static let unit: Float = 6

    // MARK: Colours

    static let fridgeWhite = HexColor(0xF1F4F7)
    static let fridgeLiner = HexColor(0xE6ECF2)
    /// The open fridge's light: a cold white.
    static let fridgeGlow = HexColor(0xEEF6FF)
    /// The under-cabinet lights, the night-light, the toaster's coils: a warm amber.
    static let warmGlow = HexColor(0xFFD08F)
    static let nightLightGlow = HexColor(0xFFE2A6)
    /// The oven clock's display.
    static let clockGlow = HexColor(0x8FE3D0)
    /// Moonlight in the window.
    static let moon = HexColor(0xF5F1E2)
    static let nightPane = HexColor(0x3A4C7A)
    static let nightGarden = HexColor(0x2C3B5E)
    static let nightHorizon = HexColor(0x7184AE)
    static let nightZenith = HexColor(0x3E4C78)
    static let nightBelow = HexColor(0x55658C)
    static let coolHaze = HexColor(0x8C9CC0)
    /// A pyjama sleeve: soft brushed flannel, a muted blue with a pale stripe (never a player colour).
    static let pyjama = HexColor(0x7686A8)
    static let pyjamaStripe = HexColor(0xDCE1EA)
    static let ice = HexColor(0xDDEDF8)
    static let milk = HexColor(0xF6F3EC)
    static let eggShell = HexColor(0xF2E6D4)
    static let cardboard = HexColor(0xC9A37A)
    /// Muted packet colours for the pantry (never a player colour).
    static let packets = [HexColor(0xD9B76A), HexColor(0xA9B98F), HexColor(0xC98E6E), HexColor(0x8FA9BF),
                          HexColor(0xD8C8A8)]

    // MARK: The room at night

    /// Turns the kitchen round the circuit to night: the backdrop, the haze, the window, its pool of light and a
    /// warm strip light under every wall cabinet. Call first thing in a scene's `build`.
    static func night(_ kit: RaceSceneKit) {
        guard let track = kit.root.parent else { return }
        let plan = RaceScenery.roomPlan(for: kit.scene.track)
        let centre = SIMD3<Float>(Float(plan.centre.x), 0, Float(plan.centre.y))
        // The warm day backdrop and haze off; night ones in their place.
        if let world = track.parent {
            for child in world.children where child.name == "skyDome" { Race3DScene.setEnabled(child, false) }
        }
        for child in track.children where child.name == "hazeCurtain" { Race3DScene.setEnabled(child, false) }
        let dome = nightDome(radius: Float(plan.domeRadius))
        dome.position = centre
        kit.root.addChild(dome)
        let haze = KitchenAtmosphere.hazeCurtain(radius: Float(plan.hazeRadius), height: Float(plan.wallHeight * 0.75),
                                                 strength: 0.3, colour: coolHaze)
        haze.position = centre + [0, -RaceKitchen.worktopDrop + 0.2, 0]
        kit.root.addChild(haze)

        guard let room = track.children.first(where: { $0.name == "kitchenRoom" }) else { return }
        let lights = Entity()
        lights.name = "nightLights"
        // The window: a night sky and the moon in the top panes, the dark garden in the bottom ones.
        if let window = room.findEntity(named: "window") {
            let panes = window.children.compactMap { $0 as? ModelEntity }.prefix(2)
            for (k, pane) in panes.enumerated() {
                pane.model?.materials = [KitchenMaterial.unlit(k == 0 ? nightPane : nightGarden)]
            }
            if let upper = panes.first {
                let size = upper.visualBounds(relativeTo: upper).extents
                let r = min(size.x, size.y) * 0.16
                let disc = MeshResource.generateCylinder(height: 0.2, radius: 1)
                let face = SIMD3<Float>(1, 1, 1)
                for (scale, colour) in [(Float(1.9), nightPane.mixed(with: moon, amount: 0.25)), (1, moon)] {
                    let m = ModelEntity(mesh: disc, materials: [KitchenMaterial.unlit(colour)])
                    m.scale = face * r * scale
                    m.scale.y = 1
                    m.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
                    m.position = upper.position + [size.x * 0.22, size.y * 0.12, scale > 1 ? 0.05 : 0.1]
                    window.addChild(m)
                }
            }
        }
        // The window's pool of light on the worktop: moonlight now.
        for pool in all(named: "lightPool", in: room) {
            for case let model as ModelEntity in pool.children {
                if let texture = KitchenTextures.softSpot() {
                    model.model?.materials = [KitchenMaterial.unlitTexture(texture, tint: KitchenLighting.nightWindow,
                                                                           opacity: 0.3, key: "midnightMoonPool")]
                }
            }
        }
        // A warm strip light under every wall cabinet, and its pool on the worktop below.
        var strips = RaceBatch()
        let stripLight = KitchenMaterial.unlit(warmGlow)
        for cabinets in all(named: "cabinets", in: room) {
            let b = cabinets.visualBounds(relativeTo: kit.root)
            let e = b.extents
            guard e.x.isFinite, e.y > 1, max(e.x, e.z) > 20 else { continue }
            let alongX = e.x >= e.z
            let length = (alongX ? e.x : e.z) * 0.92
            let c = b.center
            strips.add("strip", stripLight) { g in
                g.box(alongX ? [length, 1.2, 6] : [6, 1.2, length], corner: 0.5, segments: 1,
                      place: RaceGeometry.Place(at: [c.x, b.min.y - 0.7, c.z]))
            }
            let pool = KitchenAtmosphere.lightPool(width: alongX ? length * 1.05 : 260,
                                                   depth: alongX ? 260 : length * 1.05, strength: 0.4,
                                                   colour: warmGlow)
            pool.position = [c.x, 0.25, c.z]
            lights.addChild(pool)
        }
        if !strips.isEmpty { lights.addChild(strips.entity(name: "underCabinetLights")) }
        kit.root.addChild(lights)
    }

    /// Every entity named `name` under `root`.
    static func all(named name: String, in root: Entity) -> [Entity] {
        var found: [Entity] = []
        var stack: [Entity] = [root]
        while let e = stack.popLast() {
            if e.name == name { found.append(e) }
            stack.append(contentsOf: e.children)
        }
        return found
    }

    /// An unlit dome of `radius` seen from inside, from a muted blue at the horizon to a deeper one overhead (never
    /// black), with a band below the horizon. One draw per band.
    static func nightDome(radius: Float, bands: Int = 6) -> Entity {
        let root = Entity()
        root.name = "nightDome"
        func band(_ from: Float, _ to: Float, _ colour: HexColor) {
            var g = RaceGeometry()
            let segments = 40
            for i in 0..<segments {
                let a0 = Float(i) / Float(segments) * 2 * .pi, a1 = Float(i + 1) / Float(segments) * 2 * .pi
                func p(_ a: Float, _ e: Float) -> SIMD3<Float> {
                    SIMD3(cos(a) * cos(e), sin(e), sin(a) * cos(e)) * radius
                }
                let a = p(a0, from), b = p(a1, from), c = p(a1, to), d = p(a0, to)
                let middle = (a + b + c + d) / 4
                g.quad(a, b, c, d, normal: -simd_normalize(middle))
            }
            if let mesh = g.resource() {
                let m = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(colour)])
                root.addChild(m)
            }
        }
        band(-.pi / 2, 0, nightBelow)
        for b in 0..<bands {
            let from = Float(b) / Float(bands) * .pi / 2, to = Float(b + 1) / Float(bands) * .pi / 2
            band(from, to, nightHorizon.mixed(with: nightZenith, amount: (Double(b) + 0.5) / Double(bands)))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: Where things go

    /// Which side the inside of the road's bend is at lap fraction `f` (+1 the right, -1 the left).
    static func inside(_ kit: RaceSceneKit, at f: Double) -> Double {
        let lap = kit.scene.lapLength
        let d = (f - floor(f)) * lap
        let a = kit.scene.track.direction(atDistance: d - 60).angle
        let b = kit.scene.track.direction(atDistance: d + 60).angle
        return AngleMath.shortestDifference(from: a, to: b) >= 0 ? 1 : -1
    }

    /// The lateral just outside the rails (where the rail's outer face is).
    static func railOuter(_ kit: RaceSceneKit) -> Double {
        RaceTrackShape.railInner(halfWidth: kit.scene.track.halfWidth) + Double(RaceSceneDressing.railWidth)
    }

    /// A run of boxes following the road from `from` to `to` (lap fractions), centred `lateral` across, `width`
    /// wide and `height` tall, their bottom `base` above the road's own height (or above the worktop with
    /// `fromWorktop`), merged into `batch` under `key`.
    static func run(_ batch: inout RaceBatch, _ key: String, _ material: @autoclosure () -> any RealityKit.Material,
                    kit: RaceSceneKit, from: Double, to: Double, lateral: Double, width: Float, height: Float,
                    base: Float = 0, fromWorktop: Bool = false, corner: Float = 0) {
        let lap = kit.scene.lapLength
        var span = to - from
        if span < 0 { span += 1 }
        let pieces = max(1, Int(span * lap / 40))
        let step = span / Double(pieces)
        let length = Float(step * lap) * 1.12
        let made = material()
        for k in 0..<pieces {
            let mid = from + (Double(k) + 0.5) * step
            var p = kit.roadPoint(at: mid, lateral: lateral)
            p.y = (fromWorktop ? 0 : p.y) + base + height / 2
            let turn = kit.roadTurn(at: mid)
            batch.add(key, made) { g in
                g.box([length, height, width], corner: corner, segments: 1, place: RaceGeometry.Place(at: p, turn: turn))
            }
        }
    }

    /// A shelf beside the road on both sides from `from` to `to`, from just outside the rails out to `reach`,
    /// following the road's heights, its top `top` and its side `side`: somewhere for the bottles and jars to stand.
    static func shelf(_ kit: RaceSceneKit, from: Double, to: Double, reach: Double, top: any RealityKit.Material,
                      side: any RealityKit.Material) -> Entity {
        let root = Entity()
        let keep = CookoutKit.segments(kit, in: [(from, to)])
        let inner = railOuter(kit) - 2
        for s in [-1.0, 1.0] {
            root.addChild(CookoutKit.slab(kit, segments: keep, inner: s * inner, outer: s * (inner + reach), drop: 0.4,
                                          top: top, side: side))
        }
        return root
    }

    // MARK: Things to build with

    /// A bottle standing `height` tall, `radius` round, its liquid `liquid` showing through pale glass and a cap,
    /// merged into `batch` (three keys: glass shoulder, liquid body, cap) at `at`.
    static func bottle(_ batch: inout RaceBatch, at: SIMD3<Float>, radius: Float, height: Float, liquid: HexColor,
                       cap: HexColor) {
        let body = height * 0.68
        batch.add("liquid-\(liquid.rgb)", KitchenMaterial.glazedFood(liquid)) { g in
            g.cylinder(radius: radius, height: body, segments: 18, place: RaceGeometry.Place(at: at + [0, body / 2, 0]))
        }
        batch.add("glass", KitchenMaterial.glazedFood(HexColor(0xE8F0F2))) { g in
            g.lathe([[0, body - 0.1], [radius, body - 0.1], [radius * 0.98, body + height * 0.06],
                     [radius * 0.42, body + height * 0.2], [radius * 0.36, height * 0.95], [0, height * 0.95]],
                    segments: 18, place: RaceGeometry.Place(at: at))
        }
        batch.add("cap-\(cap.rgb)", KitchenMaterial.enamel(tint: cap)) { g in
            g.cylinder(radius: radius * 0.42, height: height * 0.07, segments: 14,
                       place: RaceGeometry.Place(at: at + [0, height * 0.97, 0]))
        }
    }

    /// A jar `height` tall with a lid, its contents `fill` showing through.
    static func jar(_ batch: inout RaceBatch, at: SIMD3<Float>, radius: Float, height: Float, fill: HexColor,
                    lid: HexColor) {
        batch.add("liquid-\(fill.rgb)", KitchenMaterial.glazedFood(fill)) { g in
            g.cylinder(radius: radius, height: height * 0.86, segments: 18,
                       place: RaceGeometry.Place(at: at + [0, height * 0.43, 0]))
        }
        batch.add("cap-\(lid.rgb)", KitchenMaterial.enamel(tint: lid)) { g in
            g.cylinder(radius: radius * 1.04, height: height * 0.14, segments: 18,
                       place: RaceGeometry.Place(at: at + [0, height * 0.93, 0]))
        }
    }

    /// A giant hand in a pyjama sleeve reaching down from above and out to the left of the road, its fingers
    /// closed round `object` (whose bottom is at the origin, `grip` up its side). Three draws for the arm.
    static func hand(holding object: Entity?, grip: Float, radius: Float) -> Entity {
        let root = Entity()
        if let object { root.addChild(object) }
        var b = RaceBatch()
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
        let r = radius + 4
        // Four fingers round the far side, the thumb round the near, the palm behind.
        for k in 0..<4 {
            let x = (Float(k) - 1.5) * 9
            b.add("skin", skin) { g in
                g.box([7.5, 24, 8], corner: 3, place: RaceGeometry.Place(at: [x, grip, r]))
            }
        }
        b.add("skin", skin) { g in
            g.box([10, 22, 8], corner: 3.5, place: RaceGeometry.Place(at: [-6, grip, -r]))
            g.box([40, 34, 16], corner: 6, place: RaceGeometry.Place(at: [0, grip + 18, -r - 8]))
        }
        // Wrist, cuff and sleeve, rising up and away from the road.
        let lean = simd_quatf(angle: -0.55, axis: [1, 0, 0])
        b.add("skin", skin) { g in
            g.cylinder(radius: 8, height: 36, place: RaceGeometry.Place(at: [0, grip + 40, -r - 22], turn: lean))
        }
        b.add("cuff", KitchenMaterial.matteFood(pyjamaStripe)) { g in
            g.cylinder(radius: 11, height: 12, place: RaceGeometry.Place(at: [0, grip + 56, -r - 33], turn: lean))
        }
        b.add("sleeve", KitchenMaterial.matteFood(pyjama)) { g in
            g.cylinder(radius: 12, height: 220, place: RaceGeometry.Place(at: [0, grip + 150, -r - 95], turn: lean))
        }
        b.add("cuff", KitchenMaterial.matteFood(pyjamaStripe)) { g in
            for k in 0..<5 {
                g.cylinder(radius: 12.3, height: 4,
                           place: RaceGeometry.Place(at: [0, grip + 90 + Float(k) * 30, -r - 56 - Float(k) * 18],
                                                     turn: lean))
            }
        }
        root.addChild(b.entity(name: "arm"))
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Lowers a hand (or anything held from above) through a hazard's cycle: out of sight while idle, coming down
    /// from high above as it warns (swaying a little, so the shadow under it is the thing to watch), set down while
    /// it acts, then lifted away.
    static func lower(_ e: Entity, phase: RaceSceneCourse.Phase, through: Double, time: Double, high: Float = 300,
                      ready: Float = 40) {
        switch phase {
        case .idle:
            Race3DScene.setEnabled(e, false)
        case .warning:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            let eased = t * t * (3 - 2 * t)
            e.position = [Float(sin(time * 2.2)) * 4 * (1 - t), high + (ready - high) * eased, 0]
            e.orientation = simd_quatf(angle: Float(sin(time * 1.7)) * 0.08 * (1 - t), axis: [1, 0, 0])
        case .acting:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            let y: Float = t < 0.15 ? ready * (1 - t / 0.15) : (t > 0.85 ? ready * (t - 0.85) / 0.15 : 0)
            e.position = [0, y, 0]
            e.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        }
    }

    /// A hand sweeping across the road (the way its knock goes) holding `object`: it comes in from the side as it
    /// warns, sweeps across while it acts.
    static func sweep(_ e: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                      time: Double) {
        var direction: Float = 1
        if case let .knock(speed) = trap.hazard.effect, speed < 0 { direction = -1 }
        let reach = Float(trap.hazard.halfWidth) + 60
        switch phase {
        case .idle:
            Race3DScene.setEnabled(e, false)
        case .warning:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            e.position = [0, 60 * (1 - t) + 4, -direction * (reach + 80 * (1 - t))]
        case .acting:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            e.position = [0, 4, -direction * reach + direction * 2 * reach * t]
        }
    }

    /// Cold mist: low veils of haze in a cool white, `count` of them across `width`, standing at the origin.
    /// Empty on low phones.
    static func mist(width: Float, height: Float, count: Int, strength: Float = 0.2) -> Entity {
        let root = Entity()
        root.name = "mist"
        guard KitchenAtmosphere.isEnabled else { return root }
        for k in 0..<count {
            let sheet = KitchenAtmosphere.hazeSheet(width: width / Float(max(1, count)) * 1.8, height: height,
                                                    strength: strength, colour: fridgeGlow)
            sheet.position = [(Float(k) + 0.5) / Float(count) * width - width / 2, 0, Float(k % 2) * 12 - 6]
            root.addChild(sheet)
        }
        return root
    }

    /// A lit pool on the road or worktop at a lap fraction (`colour` light, `size` across), just above the road.
    @discardableResult
    static func pool(_ kit: RaceSceneKit, at f: Double, lateral: Double, size: Float, colour: HexColor,
                     strength: Float = 0.35, onWorktop: Bool = false) -> Entity {
        let pool = KitchenAtmosphere.lightPool(width: size, depth: size, strength: strength, colour: colour)
        var p = kit.roadPoint(at: f, lateral: lateral, up: 0.5)
        if onWorktop { p.y = 0.4 }
        pool.position = p
        pool.orientation = kit.roadTurn(at: f)
        kit.root.addChild(pool)
        return pool
    }
}

// MARK: - 1. Fridge Door

/// Fridge Door: the shelves inside the open door, bottles and jars standing along them for walls, eggs in the egg
/// tray, the butter dish, frost everywhere and cold mist spilling off the shelves, the open fridge glowing beside
/// the circuit. A hand reaches in for the milk; eggs roll out of the tray; a bottle rolls across the top shelf; on
/// lap 2 or 3 the milk bottle drips into the bottom bin.
@MainActor
final class FridgeDoorArt: RaceSceneArt {
    private typealias F = MidnightSnackCup.FridgeDoor
    private typealias K = MidnightKit
    private var drip: Entity?
    private var mists: [(entity: Entity, base: SIMD3<Float>, phase: Float)] = []

    override func build(in kit: RaceSceneKit) {
        K.night(kit)
        let profile = GraphicsSettings.profile
        let rail = K.railOuter(kit)
        let liner = KitchenMaterial.ceramic(tint: K.fridgeLiner)
        let linerSide = KitchenMaterial.ceramic(tint: K.fridgeLiner.mixed(with: HexColor(0x7C8CA6), amount: 0.25))

        // The door's bins and shelves run out past the rails, a ledge for the bottles and jars to stand on, with a
        // clear front lip along their outer edge.
        // (Not beside the butter dish's lid, which stands clear with nothing either side.)
        let shelved = [(F.rim.to, F.butterLid.from), (F.butterLid.to, F.topShelf.from), (F.topShelf.to, F.rim.from)]
        var lips = RaceBatch()
        let lip = KitchenMaterial.glazedFood(HexColor(0xD6E6F2), opacity: profile.transparency ? 0.7 : 1)
        for range in shelved {
            kit.root.addChild(K.shelf(kit, from: range.0, to: range.1, reach: 110, top: liner, side: linerSide))
            for s in [-1.0, 1.0] {
                K.run(&lips, "lip", lip, kit: kit, from: range.0, to: range.1, lateral: s * (rail + 108), width: 4,
                      height: 26, base: -1, corner: 1.5)
            }
        }
        // Along the top shelf the left side still has its shelf; the right is the door's open edge.
        kit.root.addChild(CookoutKit.slab(kit, segments: CookoutKit.segments(kit, in: [(F.topShelf.from, F.topShelf.to)]),
                                          inner: -(rail - 2), outer: -(rail + 108), drop: 0.4, top: liner,
                                          side: linerSide))
        K.run(&lips, "lip", lip, kit: kit, from: F.topShelf.from, to: F.topShelf.to, lateral: -(rail + 108), width: 4,
              height: 26, base: -1, corner: 1.5)
        kit.root.addChild(lips.entity(name: "shelfLips"))

        // Bottles and jars standing along the shelves: the walls of the circuit.
        var b = RaceBatch()
        let liquids: [(HexColor, HexColor, Float, Float)] = [
            (K.milk, HexColor(0x8FA9BF), 24, 150), (HexColor(0xF0B24A), HexColor(0xE8E2D6), 22, 140),
            (HexColor(0xB8463A), HexColor(0xE8E2D6), 20, 120), (HexColor(0xE9D27A), HexColor(0xA9B98F), 18, 110),
            (HexColor(0x9FC27A), HexColor(0xE8E2D6), 22, 135),
        ]
        var rng = TrackRandom(seed: 0xF21D_6E)
        var f = 0.004
        var k = 0
        let skip = [(F.eggTray.from - 0.01, F.eggTray.to + 0.01), (F.butterLid.from, F.butterLid.to),
                    (0.53, 0.615), (F.rim.from - 0.01, F.rim.to + 0.01)]
        while f < 0.995 {
            defer { f += 0.017 + rng.double(0...0.008); k += 1 }
            guard !skip.contains(where: { f > $0.0 && f < $0.1 }), profile.includesProp(at: k) else { continue }
            for s in [-1.0, 1.0] {
                if s > 0 && f > F.topShelf.from && f < F.topShelf.to { continue }
                let at = kit.roadPoint(at: f, lateral: s * (rail + 52 + rng.double(-8...8)))
                let pick = liquids[(k + (s > 0 ? 2 : 0)) % liquids.count]
                if k % 3 == 2 {
                    K.jar(&b, at: at, radius: 26, height: 70 + Float(rng.double(0...20)), fill: pick.0, lid: pick.1)
                } else {
                    K.bottle(&b, at: at, radius: pick.2, height: pick.3 + Float(rng.double(-10...10)), liquid: pick.0,
                             cap: pick.1)
                }
            }
        }
        // The chicane's two tall bottles, on the inside of the jink.
        for spot in F.chicane {
            let side = K.inside(kit, at: spot.at)
            let at = kit.roadPoint(at: spot.at, lateral: side * spot.lateral)
            K.bottle(&b, at: at, radius: 46, height: 300, liquid: K.milk, cap: HexColor(0x8FA9BF))
        }
        // Eggs in the egg tray, either side of the climb, in their cups.
        let shell = KitchenMaterial.matteFood(K.eggShell)
        let cup = KitchenMaterial.ceramic(tint: K.fridgeLiner)
        var e = F.eggTray.from
        while e < F.eggTray.to {
            for s in [-1.0, 1.0] {
                let at = kit.roadPoint(at: e, lateral: s * (rail + 30))
                b.add("eggCup", cup) { g in
                    g.cylinder(radius: 22, height: 14, segments: 14, place: RaceGeometry.Place(at: at + [0, 7, 0]))
                }
                b.add("egg", shell) { g in
                    g.sphere(radius: 1, segments: 14, rings: 9,
                             place: RaceGeometry.Place(at: at + [0, 30, 0], scale: [17, 24, 17]))
                }
            }
            e += 0.008
        }
        // The butter dish: its base under the lid the road runs over, and the butter's end showing.
        let dish = KitchenMaterial.ceramic(tint: KitchenPalette.ceramic)
        K.run(&b, "dish", dish, kit: kit, from: F.butterLid.from - 0.004, to: F.butterLid.to + 0.004, lateral: 0,
              width: 196, height: 8, base: -30, corner: 3)
        kit.root.addChild(b.entity(name: "fridgeShelves"))

        // The open fridge beside the circuit, its light on: a big white cabinet, its lit liner glowing cold white,
        // glass shelves with things on them, and its light spilling across the worktop toward the road.
        if let bounds = kit.scene.track.bounds {
            let fridge = Self.fridge(width: 900, height: 980, depth: 320)
            fridge.position = [Float((bounds.min.x + bounds.max.x) / 2), 0, Float(bounds.max.y) + 420]
            fridge.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
            kit.root.addChild(fridge)
            let glow = KitchenAtmosphere.lightPool(width: 1500, depth: 900, strength: 0.42, colour: K.fridgeGlow)
            glow.position = [fridge.position.x, 0.5, Float(bounds.max.y) - 40]
            kit.root.addChild(glow)
            // Cold mist rolling out along the bottom of the fridge.
            let mist = K.mist(width: 1000, height: 70, count: 5, strength: 0.22)
            mist.position = [fridge.position.x, 0.5, Float(bounds.max.y) + 220]
            kit.root.addChild(mist)
            mists.append((mist, mist.position, 0))
        }
        // Cold mist spilling over the shelves' lips here and there.
        for (k, at) in [0.12, 0.4, 0.7, 0.9].enumerated() where profile.atmosphere {
            let mist = K.mist(width: 320, height: 34, count: 2, strength: 0.16)
            mist.position = kit.roadPoint(at: at, lateral: (k % 2 == 0 ? -1 : 1) * (rail + 90), up: -2)
            mist.orientation = kit.roadTurn(at: at)
            kit.root.addChild(mist)
            mists.append((mist, mist.position, Float(k) * 1.7))
        }
        // Cool pools of fridge light along the shelves.
        for at in [0.05, 0.2, 0.38, 0.62, 0.86] {
            K.pool(kit, at: at, lateral: 0, size: 300, colour: K.fridgeGlow, strength: 0.22)
        }

        // The drip, once the milk bottle starts dripping: a pool on the bottom bin.
        let spill = RaceSpill.road(kit, from: F.drip.from, to: F.drip.to, halfWidth: 60, lateral: -6, kind: .milk,
                                   seed: 41)
        kit.root.addChild(spill)
        Race3DScene.setEnabled(spill, false)
        drip = spill
    }

    /// An open fridge `width` wide, facing +z: its cabinet, the lit liner inside (unlit, so it glows), glass shelves
    /// with jars and a carton on them, the crisper drawers. Its origin at the middle of its foot.
    static func fridge(width w: Float, height h: Float, depth d: Float) -> Entity {
        var b = RaceBatch()
        let body = KitchenMaterial.enamel(tint: MidnightKit.fridgeWhite)
        let wall: Float = 26
        b.add("body", body) { g in
            g.box([w, wall, d], corner: 6, place: RaceGeometry.Place(at: [0, wall / 2, 0]))
            g.box([w, wall, d], corner: 6, place: RaceGeometry.Place(at: [0, h - wall / 2, 0]))
            g.box([wall, h, d], corner: 6, place: RaceGeometry.Place(at: [-w / 2 + wall / 2, h / 2, 0]))
            g.box([wall, h, d], corner: 6, place: RaceGeometry.Place(at: [w / 2 - wall / 2, h / 2, 0]))
        }
        // The liner, glowing.
        b.add("liner", KitchenMaterial.unlit(MidnightKit.fridgeGlow)) { g in
            g.box([w - wall * 2, h - wall * 2, 4], place: RaceGeometry.Place(at: [0, h / 2, -d / 2 + 4]))
            g.box([4, h - wall * 2, d - 10], place: RaceGeometry.Place(at: [-w / 2 + wall + 2, h / 2, 0]))
            g.box([4, h - wall * 2, d - 10], place: RaceGeometry.Place(at: [w / 2 - wall - 2, h / 2, 0]))
        }
        // The light itself, up in the roof.
        b.add("lamp", KitchenMaterial.unlit(HexColor(0xFFFFFF))) { g in
            g.box([120, 10, 40], corner: 4, place: RaceGeometry.Place(at: [0, h - wall - 6, -d / 4]))
        }
        // Glass shelves and the crisper drawers.
        b.add("shelf", KitchenMaterial.glazedFood(HexColor(0xDCEAF2))) { g in
            for y in [h * 0.3, h * 0.52, h * 0.74] {
                g.box([w - wall * 2, 6, d - 20], place: RaceGeometry.Place(at: [0, y, 0]))
            }
            g.box([w - wall * 2 - 20, h * 0.2, d - 30], corner: 10, place: RaceGeometry.Place(at: [0, wall + h * 0.1, 4]))
        }
        // Things on the shelves.
        var rng = TrackRandom(seed: 0xF81D)
        for (row, y) in [h * 0.3, h * 0.52, h * 0.74].enumerated() {
            var x = -w / 2 + wall + 70
            while x < w / 2 - wall - 70 {
                let pick = rng.int(0...3)
                let colour = MidnightKit.packets[(row * 2 + pick) % MidnightKit.packets.count]
                if pick == 0 {
                    MidnightKit.jar(&b, at: [x, y + 3, Float(rng.double(-40...40))], radius: 38, height: 110,
                                    fill: colour, lid: KitchenPalette.ceramic)
                } else if pick == 1 {
                    MidnightKit.bottle(&b, at: [x, y + 3, Float(rng.double(-40...40))], radius: 30,
                                       height: Float(rng.double(150...190)), liquid: colour, cap: KitchenPalette.ceramic)
                } else {
                    b.add("packet-\(colour.rgb)", KitchenMaterial.matteFood(colour)) { g in
                        g.box([80, 120, 80], corner: 4, place: RaceGeometry.Place(at: [x, y + 63, -20]))
                    }
                }
                x += Float(rng.double(110...160))
            }
        }
        return b.entity(name: "fridge")
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handBottle:
            var b = RaceBatch()
            MidnightKit.bottle(&b, at: .zero, radius: 26, height: 150, liquid: trap.hazard.event == nil
                               ? MidnightKit.milk : HexColor(0xF0B24A), cap: HexColor(0x8FA9BF))
            return MidnightKit.hand(holding: b.entity(name: "bottle"), grip: 70, radius: 26)
        case L.rollingEgg:
            let root = Entity()
            let spin = Entity()
            spin.name = "spin"
            var b = RaceBatch()
            b.add("egg", KitchenMaterial.matteFood(MidnightKit.eggShell)) { g in
                g.sphere(radius: 1, segments: 16, rings: 10, place: RaceGeometry.Place(scale: [30, 22, 22]))
            }
            spin.addChild(b.entity(name: "egg"))
            root.addChild(spin)
            return root
        case L.rollingBottle:
            let root = Entity()
            let spin = Entity()
            spin.name = "spin"
            var b = RaceBatch()
            MidnightKit.bottle(&b, at: [0, -65, 0], radius: 22, height: 130, liquid: HexColor(0x9FC27A),
                               cap: HexColor(0xE8E2D6))
            let lying = b.entity(name: "bottle")
            lying.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            spin.addChild(lying)
            root.addChild(spin)
            return root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                          time: Double) -> Bool {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handBottle:
            MidnightKit.lower(object, phase: phase, through: through, time: time)
        case L.rollingEgg:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 22, phase: phase, through: through, time: time)
        case L.rollingBottle:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 22, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        if let drip { let on = events.isOn(F.milkDrips); if drip.isEnabled != on { Race3DScene.setEnabled(drip, on) } }
        // The mist drifts slowly to and fro.
        for m in mists {
            let t = Float(displayTime) * 0.35 + m.phase
            m.entity.position = m.base + [sin(t) * 10, 0, cos(t * 0.7) * 6]
        }
    }
}

// MARK: - 2. Freezer Drawer

/// Freezer Drawer: the drawer pulled out, its frosted white walls round the circuit, packed snow on its floor, ice
/// cubes frozen into the snow where the road humps over them, the ice-cube tray with cubes in its cells, a bag of
/// frozen peas, the ice-cream tub and a box of waffles, the ice maker up at the start and cold mist pouring over the
/// drawer's front. A scoop digs into the snow; cubes tumble across from the ice maker; on lap 2 or 3 it dumps a
/// fresh load and the far corner freezes into a sheet of ice.
@MainActor
final class FreezerDrawerArt: RaceSceneArt {
    private typealias Z = MidnightSnackCup.FreezerDrawer
    private typealias K = MidnightKit
    private var iceSheet: Entity?
    private var mists: [(entity: Entity, base: SIMD3<Float>, phase: Float)] = []

    override func build(in kit: RaceSceneKit) {
        K.night(kit)
        let profile = GraphicsSettings.profile
        let rail = K.railOuter(kit)
        var b = RaceBatch()

        // The drawer: packed snow over its whole floor, frosted white plastic walls round it, a handle on the front.
        if let bounds = kit.scene.track.bounds {
            let pad: Float = 230
            let x0 = Float(bounds.min.x) - pad, x1 = Float(bounds.max.x) + pad
            let z0 = Float(bounds.min.y) - pad, z1 = Float(bounds.max.y) + pad
            let snow = RaceSceneSurfaces.material(.snow, base: RaceSurfacePatterns.base(.snow),
                                                  check: KitchenPalette.ginghamCheck, shade: -0.08)
                ?? KitchenMaterial.matteFood(RaceSurfacePatterns.base(.snow))
            if let mesh = CookoutKit.flat([[x0, 0.6, z0], [x1, 0.6, z0], [x0, 0.6, z1], [x1, 0.6, z1]],
                                          uvScale: 1 / RaceSceneSurfaces.tile) {
                kit.root.addChild(ModelEntity(mesh: mesh, materials: [snow]))
            }
            let wall = KitchenMaterial.ceramic(tint: K.fridgeWhite)
            let h: Float = 150, t: Float = 24
            let w = x1 - x0, d = z1 - z0, mx = (x0 + x1) / 2, mz = (z0 + z1) / 2
            b.add("drawer", wall) { g in
                g.box([w + t * 2, h, t], corner: 8, place: RaceGeometry.Place(at: [mx, h / 2, z0 - t / 2]))
                g.box([w + t * 2, h, t], corner: 8, place: RaceGeometry.Place(at: [mx, h / 2, z1 + t / 2]))
                g.box([t, h, d], corner: 8, place: RaceGeometry.Place(at: [x0 - t / 2, h / 2, mz]))
                g.box([t, h, d], corner: 8, place: RaceGeometry.Place(at: [x1 + t / 2, h / 2, mz]))
            }
            b.add("handle", KitchenMaterial.steelBrushed) { g in
                g.box([w * 0.5, 16, 22], corner: 6, place: RaceGeometry.Place(at: [mx, h * 0.7, z1 + t + 11]))
            }
            // The freezer's own light, cold white, over the drawer, and its pool.
            let glow = KitchenAtmosphere.lightPool(width: w * 0.9, depth: d * 0.9, strength: 0.25, colour: K.fridgeGlow)
            glow.position = [mx, 0.9, mz]
            kit.root.addChild(glow)
            // Cold mist pouring over the drawer's front edge.
            if profile.atmosphere {
                let mist = K.mist(width: w * 0.9, height: 90, count: 6, strength: 0.2)
                mist.position = [mx, h - 40, z1 + t + 4]
                kit.root.addChild(mist)
                mists.append((mist, mist.position, 0))
            }
        }

        // Ice cubes frozen into the snow where the road humps over them: a glossy slab under each hump, and cubes
        // poking out of the snow beside the road.
        let ice = KitchenMaterial.glazedFood(K.ice)
        let iceDeep = KitchenMaterial.glazedFood(K.ice.mixed(with: HexColor(0x8FB4D8), amount: 0.35))
        for k in 0..<Z.cubeBumps {
            let at = Z.cubes.from + (Double(k) + 0.5) * Z.bumpEvery
            let crest = kit.roadPoint(at: at, lateral: 0)
            let turn = kit.roadTurn(at: at)
            b.add("iceSlab", ice) { g in
                g.box([30, 6, 146], corner: 3, segments: 2,
                      place: RaceGeometry.Place(at: crest + [0, -2.6, 0], turn: turn))
            }
            for s in [-1.0, 1.0] {
                let p = kit.roadPoint(at: at, lateral: s * (rail + 22))
                let tilt = simd_quatf(angle: Float(k % 3) * 0.3 + 0.2, axis: simd_normalize(SIMD3<Float>(1, 0.2, 0.4)))
                b.add("iceCube", iceDeep) { g in
                    g.box([46, 46, 46], corner: 8, segments: 2, place: RaceGeometry.Place(at: p + [0, 8, 0], turn: tilt))
                }
            }
        }
        // The ice-cube tray: its cells along both sides of the road, a cube in each.
        let tray = KitchenMaterial.glazedFood(HexColor(0xE9F1F7))
        let trayKeep = CookoutKit.segments(kit, in: [(Z.trayClimb.from, Z.gap.from)])
        for s in [-1.0, 1.0] {
            kit.root.addChild(CookoutKit.slab(kit, segments: trayKeep, inner: s * (rail - 2), outer: s * (rail + 70),
                                              drop: 0.4, top: tray, side: tray))
        }
        var c = Z.trayClimb.to
        while c < Z.gap.from - 0.004 {
            for s in [-1.0, 1.0] {
                let p = kit.roadPoint(at: c, lateral: s * (rail + 34))
                let turn = kit.roadTurn(at: c)
                b.add("cell", tray) { g in
                    g.box([50, 14, 62], corner: 3, place: RaceGeometry.Place(at: p + [0, 7, 0], turn: turn))
                }
                b.add("iceCube", iceDeep) { g in
                    g.box([36, 30, 44], corner: 7, segments: 2, place: RaceGeometry.Place(at: p + [0, 15, 0], turn: turn))
                }
            }
            c += 0.011
        }
        // The bag of frozen peas: a crinkled pillow of a bag under the road, crimped at its ends, a muted green band
        // round it, frost on it, peas spilled by it.
        let bag = KitchenMaterial.glazedFood(HexColor(0xDCE8DA))
        let band = KitchenMaterial.matteFood(HexColor(0x8FAE7E))
        // As wide as the road on it (no wider: off its edge you fall).
        K.run(&b, "bag", bag, kit: kit, from: Z.gap.to, to: Z.bagEnd.to, lateral: 0, width: 156, height: 40,
              base: -42, corner: 14)
        K.run(&b, "bagBand", band, kit: kit, from: Z.gap.to + 0.012, to: Z.gap.to + 0.03, lateral: 0, width: 160,
              height: 34, base: -40, corner: 12)
        let pea = KitchenMaterial.glazedFood(HexColor(0x7FAF5A))
        var rng = TrackRandom(seed: 0xBEA5)
        for _ in 0..<(18 * max(1, Int(profile.propDensity * 2))) {
            let f = rng.double(Z.gap.to...Z.bagEnd.to)
            let s: Double = rng.unit() < 0.5 ? -1 : 1
            var p = kit.roadPoint(at: f, lateral: s * rng.double(130...210))
            p.y = 7
            b.add("pea", pea) { g in g.sphere(radius: 7, segments: 10, rings: 6, place: RaceGeometry.Place(at: p)) }
        }
        // The ice-cream tub and the box of waffles either side of the S.
        let tubSide = K.inside(kit, at: Z.tub.at)
        let tubAt = kit.roadPoint(at: Z.tub.at, lateral: tubSide * abs(Z.tub.lateral))
        b.add("tub", KitchenMaterial.ceramic(tint: HexColor(0xF3E9DA))) { g in
            g.lathe([[0, 0], [150, 0], [168, 190], [0, 190]], segments: 28,
                    place: RaceGeometry.Place(at: [tubAt.x, 0.6, tubAt.z]))
        }
        b.add("tubBand", KitchenMaterial.matteFood(HexColor(0xD9A3A8))) { g in
            g.lathe([[154, 60], [162, 130]], segments: 28, place: RaceGeometry.Place(at: [tubAt.x, 0.6, tubAt.z],
                                                                                    scale: [1.01, 1, 1.01]))
        }
        b.add("tubLid", KitchenMaterial.enamel(tint: HexColor(0xD9A3A8))) { g in
            g.cylinder(radius: 174, height: 14, segments: 28, place: RaceGeometry.Place(at: [tubAt.x, 197, tubAt.z]))
        }
        let waffleAt = kit.roadPoint(at: Z.waffles.at, lateral: -tubSide * abs(Z.waffles.lateral))
        let waffleTurn = kit.roadTurn(at: Z.waffles.at)
        b.add("waffleBox", KitchenMaterial.matteFood(HexColor(0xD8B677))) { g in
            g.box([320, 110, 220], corner: 6, place: RaceGeometry.Place(at: [waffleAt.x, 55.6, waffleAt.z], turn: waffleTurn))
        }
        b.add("waffleBand", KitchenMaterial.matteFood(HexColor(0x8FA9BF))) { g in
            g.box([322, 30, 222], corner: 6, place: RaceGeometry.Place(at: [waffleAt.x, 80, waffleAt.z], turn: waffleTurn))
        }
        // Frost heaped along the rails.
        let frost = KitchenMaterial.matteFood(HexColor(0xF7FAFD))
        var d = 0.0
        while d < 1 {
            if profile.includesProp(at: Int(d * 1000)) {
                for s in [-1.0, 1.0] where !(d > Z.trayClimb.from && d < Z.bagEnd.to) {
                    let p = kit.roadPoint(at: d, lateral: s * (rail + 14 + rng.double(0...20)))
                    let r = Float(rng.double(10...22))
                    b.add("drift", frost) { g in
                        g.sphere(radius: 1, segments: 10, rings: 5, place: RaceGeometry.Place(at: p, scale: [r * 1.8, r * 0.6, r]))
                    }
                }
            }
            d += 0.013
        }
        // The ice maker at the start: a white box up on the drawer's side with its chute over the road.
        let makerAt = kit.roadPoint(at: 0.2, lateral: -(rail + 120))
        let makerTurn = kit.roadTurn(at: 0.2)
        b.add("maker", KitchenMaterial.enamel(tint: K.fridgeWhite)) { g in
            g.box([200, 220, 140], corner: 12, place: RaceGeometry.Place(at: [makerAt.x, 110, makerAt.z], turn: makerTurn))
        }
        b.add("makerLight", KitchenMaterial.unlit(HexColor(0x9FD8FF))) { g in
            g.box([20, 8, 4], corner: 2, place: RaceGeometry.Place(at: [makerAt.x, 180, makerAt.z] + makerTurn.act([0, 0, 72]),
                                                                    turn: makerTurn))
        }
        kit.root.addChild(b.entity(name: "freezer"))

        // The far corner's sheet of ice, once the ice maker has dumped its load.
        let sheet = RaceSpill.road(kit, from: Z.iceSheet.from, to: Z.iceSheet.to, halfWidth: 66, lateral: 0,
                                   kind: .water, colour: K.ice, seed: 23)
        kit.root.addChild(sheet)
        Race3DScene.setEnabled(sheet, false)
        iceSheet = sheet
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.scoop:
            // An ice-cream scoop, its steel bowl down, its handle up toward the hand.
            var b = RaceBatch()
            b.add("steel", KitchenMaterial.steel) { g in
                g.sphere(radius: 1, segments: 16, rings: 8, place: RaceGeometry.Place(at: [0, 14, 0], scale: [26, 16, 26]))
                g.cylinder(radius: 5, height: 70, place: RaceGeometry.Place(at: [0, 50, -24],
                                                                             turn: simd_quatf(angle: -0.6, axis: [1, 0, 0])))
            }
            b.add("grip", KitchenMaterial.enamel(tint: HexColor(0x8FA9BF))) { g in
                g.cylinder(radius: 7, height: 60, place: RaceGeometry.Place(at: [0, 98, -58],
                                                                             turn: simd_quatf(angle: -0.6, axis: [1, 0, 0])))
            }
            return MidnightKit.hand(holding: b.entity(name: "scoop"), grip: 96, radius: 8)
        case L.tumblingCubes:
            let root = Entity()
            let spin = Entity()
            spin.name = "spin"
            var b = RaceBatch()
            for (k, x) in [-30.0, 0, 28].enumerated() {
                let tilt = simd_quatf(angle: Float(k) * 0.7, axis: simd_normalize(SIMD3<Float>(1, 0.3, 0.2)))
                b.add("ice", KitchenMaterial.glazedFood(MidnightKit.ice)) { g in
                    g.box([30, 30, 30], corner: 6, segments: 2, place: RaceGeometry.Place(at: [Float(x), 0, Float(k) * 8 - 8],
                                                                                           turn: tilt))
                }
            }
            spin.addChild(b.entity(name: "cubes"))
            root.addChild(spin)
            return root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                          time: Double) -> Bool {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.scoop:
            MidnightKit.lower(object, phase: phase, through: through, time: time, high: 260, ready: 50)
        case L.tumblingCubes:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 18, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        if let iceSheet {
            let on = events.isOn(Z.iceMaker)
            if iceSheet.isEnabled != on { Race3DScene.setEnabled(iceSheet, on) }
        }
        for m in mists {
            let t = Float(displayTime) * 0.3 + m.phase
            m.entity.position = m.base + [sin(t) * 14, -abs(sin(t * 0.5)) * 8, 0]
        }
    }
}

// MARK: - 3. Pantry Shelf

/// Pantry Shelf: canyons of cereal boxes on the pantry shelf, packets and jars of pasta and rice, the warm light
/// from the hall spilling in, a tipped box with cereal pouring out of it onto a heap, then the counter and the
/// toaster (its slots glowing warm, toast popping up out of them) and the bread board beyond it. On lap 2 or 3 a
/// second box tips over into the canyon.
@MainActor
final class PantryShelfArt: RaceSceneArt {
    private typealias P = MidnightSnackCup.PantryShelf
    private typealias K = MidnightKit
    private var secondBox: Entity?
    private var canyonSpill: Entity?
    private var tipped: Float = 0
    private var lastTime: Double?

    override func build(in kit: RaceSceneKit) {
        K.night(kit)
        let profile = GraphicsSettings.profile
        let rail = K.railOuter(kit)
        var b = RaceBatch()
        let shelfTop = KitchenMaterial.paintedWood(tint: KitchenPalette.cabinetCream)
        let shelfSide = KitchenMaterial.paintedWood(tint: KitchenPalette.cabinetCream.mixed(with: KitchenPalette.woodDark,
                                                                                            amount: 0.2))
        // The pantry shelf out either side of the canyon, the cereal boxes standing on it.
        let canyon = [(P.box.to, P.board.from)]
        let keep = CookoutKit.segments(kit, in: canyon)
        for s in [-1.0, 1.0] {
            kit.root.addChild(CookoutKit.slab(kit, segments: keep, inner: s * (rail - 2), outer: s * (rail + 150),
                                              drop: 0.4, top: shelfTop, side: shelfSide))
        }
        // The cereal boxes: tall, muted, a cream panel on the face toward the road, a bowl in the panel. Merged per
        // colour, so the whole canyon is a handful of draws.
        var rng = TrackRandom(seed: 0xCE2EA1)
        var f = P.box.to + 0.006
        var k = 0
        let end = P.board.from + 1
        while f < end - 0.004 {
            defer { f += 0.021 + rng.double(0...0.006); k += 1 }
            let x = f - floor(f)
            guard !(x > P.field.from - 0.01 && x < P.field.to), profile.includesProp(at: k) else { continue }
            for s in [-1.0, 1.0] {
                let tint = K.packets[(k + (s > 0 ? 2 : 0)) % K.packets.count]
                let h = Float(rng.double(240...320)), w = Float(rng.double(150...190)), dpt: Float = 60
                let base = kit.roadPoint(at: x, lateral: s * (rail + 50))
                // Face the road: the box's wide side along the road, its front toward it.
                let turn = kit.roadTurn(at: x)
                let toward = turn.act(SIMD3<Float>(0, 0, s > 0 ? -1 : 1))
                b.add("box-\(tint.rgb)", KitchenMaterial.paintedWood(tint: tint)) { g in
                    g.box([w, h, dpt], corner: 3, place: RaceGeometry.Place(at: base + [0, h / 2, 0], turn: turn))
                }
                b.add("panel", KitchenMaterial.matteFood(KitchenPalette.cabinetCream)) { g in
                    g.box([w * 0.76, h * 0.5, 2], corner: 2,
                          place: RaceGeometry.Place(at: base + [0, h * 0.5, 0] + toward * (dpt / 2 + 0.6), turn: turn))
                }
                b.add("bowl", KitchenMaterial.matteFood(KitchenPalette.glazes[1].mixed(with: KitchenPalette.ceramic,
                                                                                       amount: 0.3))) { g in
                    g.cylinder(radius: w * 0.18, height: 2, segments: 20,
                               place: RaceGeometry.Place(at: base + [0, h * 0.48, 0] + toward * (dpt / 2 + 1.2),
                                                         turn: turn * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
                }
                b.add("band-\(tint.rgb)", KitchenMaterial.matteFood(tint.mixed(with: KitchenPalette.syrup, amount: 0.3))) { g in
                    g.box([w + 0.5, h * 0.09, dpt + 0.5], corner: 2,
                          place: RaceGeometry.Place(at: base + [0, h * 0.92, 0], turn: turn))
                }
            }
        }
        // Jars of pasta, rice and lentils on the outside of the second bend.
        for (n, at) in [0.205, 0.225, 0.245].enumerated() {
            let side = -K.inside(kit, at: at)
            let p = kit.roadPoint(at: at, lateral: side * (rail + 50))
            K.jar(&b, at: p, radius: 50, height: 170, fill: [HexColor(0xE6CF8A), HexColor(0xF1EADB), HexColor(0xB5764A)][n],
                  lid: HexColor(0xB89870))
        }
        // The tipped box at the cereal field, lying on its side, its mouth toward the road, cereal heaped out of it.
        let tipAt = kit.roadPoint(at: P.pour, lateral: -(rail + 110))
        let tipTurn = kit.roadTurn(at: P.pour)
        b.add("box-tipped", KitchenMaterial.paintedWood(tint: K.packets[0])) { g in
            g.box([300, 60, 180], corner: 3, place: RaceGeometry.Place(at: tipAt + [0, 30, 0], turn: tipTurn))
        }
        b.add("panel", KitchenMaterial.matteFood(KitchenPalette.cabinetCream)) { g in
            g.box([230, 2, 140], corner: 2, place: RaceGeometry.Place(at: tipAt + [0, 61, 0], turn: tipTurn))
        }
        // The heap: flakes and rings piled over the field's verges.
        let flake = KitchenMaterial.matteFood(RaceSurfacePatterns.base(.cereal))
        let toasted = KitchenMaterial.matteFood(RaceSurfacePatterns.base(.cereal).mixed(with: KitchenPalette.syrup, amount: 0.35))
        let ring = KitchenMaterial.matteFood(HexColor(0xE2C48C))
        for n in 0..<(70 * max(1, Int(profile.propDensity * 2))) {
            let at = rng.double(P.field.from...P.field.to)
            let s: Double = rng.unit() < 0.5 ? -1 : 1
            let p = kit.roadPoint(at: at, lateral: s * rng.double(75...(rail + 40)))
            let r = Float(rng.double(5...10))
            let tilt = simd_quatf(angle: Float(rng.double(-0.6...0.6)), axis: simd_normalize(SIMD3<Float>(1, 0, Float(rng.double(-1...1)))))
            if n % 4 == 0 {
                b.add("ring", ring) { g in
                    g.torus(major: r * 0.7, minor: r * 0.3, segments: 12, sides: 6,
                            place: RaceGeometry.Place(at: p + [0, r * 0.3, 0], turn: tilt * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
                }
            } else {
                b.add(n % 3 == 0 ? "toasted" : "flake", n % 3 == 0 ? toasted : flake) { g in
                    g.box([r * 2, r * 0.4, r * 1.6], corner: r * 0.15, segments: 1,
                          place: RaceGeometry.Place(at: p + [0, r * 0.3, 0], turn: tilt))
                }
            }
        }
        // The warm light from the hall spilling across the shelf.
        for at in [0.06, 0.17, 0.3] {
            K.pool(kit, at: at, lateral: 0, size: 380, colour: K.warmGlow, strength: 0.28)
        }

        // The toaster: its body under the road's top, its slots dark with a warm glow down in them, the lever and
        // the dial on its side.
        let steel = KitchenMaterial.steelBrushed
        K.run(&b, "toaster", steel, kit: kit, from: P.toasterClimb.to - 0.004, to: P.gap.from, lateral: 0,
              width: 172, height: Float(P.toaster) - 1, base: -Float(P.toaster) + 0.3, corner: 18)
        let slot = KitchenMaterial.matteFood(KitchenPalette.castIron)
        let coil = KitchenMaterial.unlit(HexColor(0xFF9A4A))
        for (n, at) in P.slots.enumerated() {
            let lateral: Double = n == 0 ? -30 : 30
            let p = kit.roadPoint(at: at, lateral: lateral, up: 0.25)
            let turn = kit.roadTurn(at: at)
            b.add("slot", slot) { g in g.box([44, 0.6, 16], corner: 0.2, segments: 1, place: RaceGeometry.Place(at: p, turn: turn)) }
            b.add("coil", coil) { g in
                g.box([38, 0.6, 6], segments: 1, place: RaceGeometry.Place(at: p + [0, 0.2, 0], turn: turn))
            }
            K.pool(kit, at: at, lateral: lateral, size: 120, colour: HexColor(0xFFB070), strength: 0.35)
        }
        let leverAt = kit.roadPoint(at: (P.toasterClimb.to + P.gap.from) / 2, lateral: 92)
        let leverTurn = kit.roadTurn(at: (P.toasterClimb.to + P.gap.from) / 2)
        b.add("lever", KitchenMaterial.enamel(tint: KitchenPalette.castIron)) { g in
            g.box([30, 14, 18], corner: 4, place: RaceGeometry.Place(at: leverAt + [0, -30, 0], turn: leverTurn))
        }
        b.add("dial", KitchenMaterial.unlit(HexColor(0xFFB070))) { g in
            g.cylinder(radius: 9, height: 3, segments: 16,
                       place: RaceGeometry.Place(at: leverAt + [0, -58, 0] + leverTurn.act([30, 0, 0]),
                                                 turn: leverTurn * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        // A loaf by the bread board.
        let loafSide = K.inside(kit, at: P.breadBoardEnd)
        DinnerCupArt.onWorktop(KitchenProps.breadLoaf(unit: K.unit), kit: kit, at: P.breadBoardEnd - 0.01,
                               lateral: loafSide * 260, turn: 0.4)
        kit.root.addChild(b.entity(name: "pantry"))

        // The second box, standing at the canyon's edge, that tips over into it on lap 2 or 3, and the cereal on the
        // canyon floor once it has.
        let holder = Entity()
        let body = Entity()
        var sb = RaceBatch()
        sb.add("box", KitchenMaterial.paintedWood(tint: K.packets[3])) { g in
            g.box([170, 300, 60], corner: 3, place: RaceGeometry.Place(at: [0, 150, 30]))
        }
        sb.add("panel", KitchenMaterial.matteFood(KitchenPalette.cabinetCream)) { g in
            g.box([130, 150, 2], corner: 2, place: RaceGeometry.Place(at: [0, 150, -0.8]))
        }
        body.addChild(sb.entity(name: "secondBox"))
        holder.addChild(body)
        let mid = (P.canyonSpill.from + P.canyonSpill.to) / 2
        let side = -K.inside(kit, at: mid)
        holder.position = kit.roadPoint(at: mid, lateral: side * (rail + 60))
        holder.orientation = kit.roadTurn(at: mid) * simd_quatf(angle: side > 0 ? 0 : .pi, axis: [0, 1, 0])
        kit.root.addChild(holder)
        secondBox = body
        let spill = Entity()
        var cb = RaceBatch()
        for n in 0..<(90 * max(1, Int(profile.propDensity * 2))) {
            let at = rng.double(P.canyonSpill.from...P.canyonSpill.to)
            let p = kit.roadPoint(at: at, lateral: rng.double(-(rail + 30)...(rail + 30)))
            let r = Float(rng.double(4...8))
            let tilt = simd_quatf(angle: Float(rng.double(-0.5...0.5)), axis: simd_normalize(SIMD3<Float>(1, 0, Float(rng.double(-1...1)))))
            cb.add(n % 3 == 0 ? "toasted" : "flake", n % 3 == 0 ? toasted : flake) { g in
                g.box([r * 2, r * 0.4, r * 1.6], corner: r * 0.15, segments: 1, place: RaceGeometry.Place(at: p + [0, 0.8, 0], turn: tilt))
            }
        }
        spill.addChild(cb.entity(name: "canyonCereal"))
        kit.root.addChild(spill)
        Race3DScene.setEnabled(spill, false)
        canyonSpill = spill
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handBox:
            var b = RaceBatch()
            b.add("box", KitchenMaterial.paintedWood(tint: K.packets[1])) { g in
                g.box([60, 260, 160], corner: 3, place: RaceGeometry.Place(at: [0, 130, 0]))
            }
            return MidnightKit.hand(holding: b.entity(name: "box"), grip: 150, radius: 80)
        case L.pouringCereal:
            // A box tipped over the road, cereal streaming out of its mouth onto a heap that grows.
            let root = Entity()
            var b = RaceBatch()
            b.add("box", KitchenMaterial.paintedWood(tint: K.packets[trap.hazard.event == nil ? 2 : 4])) { g in
                g.box([150, 220, 55], corner: 3, place: RaceGeometry.Place(at: [0, 0, 0]))
            }
            let boxEntity = b.entity(name: "box")
            boxEntity.name = "pourBox"
            root.addChild(boxEntity)
            var s = RaceBatch()
            var rng = TrackRandom(seed: UInt64(trap.distance.rounded()))
            for _ in 0..<26 {
                let p = SIMD3<Float>(Float(rng.double(-8...8)), Float(rng.double(0...150)), Float(rng.double(-8...8)))
                s.add("flake", KitchenMaterial.matteFood(RaceSurfacePatterns.base(.cereal))) { g in
                    g.box([10, 2, 8], corner: 1, segments: 1, place: RaceGeometry.Place(at: p))
                }
            }
            let stream = s.entity(name: "stream")
            root.addChild(stream)
            var h = RaceBatch()
            for _ in 0..<40 {
                let a = Float(rng.double(0...(2 * .pi))), r = Float(rng.double(0...36))
                let p = SIMD3<Float>(cos(a) * r, Float(rng.double(0...10)) * (1 - r / 40), sin(a) * r)
                h.add("flake", KitchenMaterial.matteFood(RaceSurfacePatterns.base(.cereal))) { g in
                    g.box([12, 2.5, 9], corner: 1, segments: 1,
                          place: RaceGeometry.Place(at: p, turn: simd_quatf(angle: a, axis: [0, 1, 0])))
                }
            }
            let heap = h.entity(name: "heap")
            root.addChild(heap)
            KitchenProps.castsShadows(root, false)
            return root
        case L.toast:
            var b = RaceBatch()
            b.add("toast", KitchenMaterial.matteFood(KitchenPalette.crust)) { g in
                g.box([40, 52, 8], corner: 5, place: RaceGeometry.Place(at: [0, 26, 0]))
            }
            b.add("crumb", KitchenMaterial.matteFood(HexColor(0xF0DDB4))) { g in
                g.box([34, 44, 8.4], corner: 4, place: RaceGeometry.Place(at: [0, 26, 0]))
            }
            let root = Entity()
            let slice = b.entity(name: "slice")
            slice.name = "slice"
            root.addChild(slice)
            return root
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                          time: Double) -> Bool {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handBox:
            MidnightKit.sweep(object, trap: trap, phase: phase, through: through, time: time)
        case L.pouringCereal:
            let box = object.findEntity(named: "pourBox"), stream = object.findEntity(named: "stream")
            let heap = object.findEntity(named: "heap")
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                let t = Float(through)
                box?.position = [0, 260, -40]
                box?.orientation = simd_quatf(angle: 0.3 + 1.0 * t, axis: [1, 0, 0])
                if let stream { Race3DScene.setEnabled(stream, t > 0.6) }
                heap?.scale = [1, 0.1 + 0.4 * t, 1]
            case .acting:
                Race3DScene.setEnabled(object, true)
                box?.position = [0, 260, -40]
                box?.orientation = simd_quatf(angle: 1.4, axis: [1, 0, 0])
                if let stream {
                    Race3DScene.setEnabled(stream, through < 0.85)
                    stream.position = [0, Float((time * 140).truncatingRemainder(dividingBy: 40)) - 20, 0]
                }
                heap?.scale = [1, 0.5 + 0.5 * Float(min(1, through * 2)), 1]
            }
        case L.toast:
            // Down in the slot while idle; rising and jiggling as it warns; popped right up while it acts.
            switch phase {
            case .idle:
                object.position = [0, -50, 0]
            case .warning:
                let t = Float(through)
                object.position = [Float(sin(time * 30)) * 0.8 * t, -50 + 22 * t, 0]
            case .acting:
                let t = Float(through)
                let up: Float = t < 0.2 ? t / 0.2 : (t > 0.8 ? (1 - t) / 0.2 : 1)
                object.position = [0, -28 + 70 * up, 0]
            }
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        let on = events.isOn(P.secondBox)
        if let canyonSpill, canyonSpill.isEnabled != on { Race3DScene.setEnabled(canyonSpill, on) }
        // The second box lurches toward the canyon once the event comes on, then stays leaning.
        let dt = lastTime.map { max(0, min(0.1, displayTime - $0)) } ?? 0
        lastTime = displayTime
        let target: Float = on ? 1 : 0
        if tipped != target {
            tipped = on ? min(1, tipped + Float(dt) * 2.2) : 0
            let eased = tipped * tipped
            // It leans out over the canyon (karts pass under it), its cereal pouring onto the floor.
            secondBox?.orientation = simd_quatf(angle: -eased * 0.4, axis: [1, 0, 0])
        }
    }
}

// MARK: - 4. Kitchen Counter

/// Kitchen Counter: the counter under the warm cabinet lights. The night-light glowing by the backsplash with its
/// warm pool, a cookie jar, the microwave open with its light on and its glass turntable turning, the oven's front
/// with its clock glowing and a tipped glass of milk spilled across it, the cat curled up asleep on the counter, a
/// mug of cocoa set down beside it, and the milk carton by the home straight (it tips over on lap 2 or 3, and a tea
/// towel comes to mop up).
@MainActor
final class KitchenCounterArt: RaceSceneArt {
    private typealias C = MidnightSnackCup.KitchenCounter
    private typealias K = MidnightKit
    private var carton: Entity?
    private var spread: Entity?
    private var tipped: Float = 0
    private var lastTime: Double?
    private var turntable: Entity?

    override func build(in kit: RaceSceneKit) {
        K.night(kit)
        let profile = GraphicsSettings.profile
        let rail = K.railOuter(kit)
        var b = RaceBatch()

        // The night-light: a frosted dome on a small white plug by the backsplash, glowing warm, with its pool.
        let nl = kit.roadPoint(at: C.nightLight.at, lateral: C.nightLight.lateral)
        b.add("plug", KitchenMaterial.enamel(tint: K.fridgeWhite)) { g in
            g.box([60, 70, 40], corner: 10, place: RaceGeometry.Place(at: [nl.x, 35.5, nl.z]))
        }
        b.add("nightLight", KitchenMaterial.unlit(K.nightLightGlow)) { g in
            g.sphere(radius: 1, segments: 18, rings: 10, place: RaceGeometry.Place(at: [nl.x, 92, nl.z], scale: [44, 36, 44]))
        }
        let glow = KitchenAtmosphere.lightPool(width: 620, depth: 620, strength: 0.5, colour: K.nightLightGlow)
        glow.position = [nl.x, 0.6, nl.z]
        kit.root.addChild(glow)
        // The cookie jar the road swerves round, on the inside of the swerve.
        let jarAt = kit.roadPoint(at: C.cookieJar, lateral: K.inside(kit, at: C.cookieJar) * (rail + 95))
        K.jar(&b, at: [jarAt.x, 0.5, jarAt.z], radius: 85, height: 200, fill: KitchenPalette.cookie, lid: HexColor(0xB89870))
        // Warm pools from the cabinet lights along the counter.
        for at in [0.1, 0.24, 0.43, 0.62, 0.8, 0.95] {
            K.pool(kit, at: at, lateral: 0, size: 420, colour: K.warmGlow, strength: 0.26)
        }

        // The microwave: its sides along the road, its roof with the light in it, its floor under the turntable
        // with the roller ring, the door swung open at the way in.
        let enamel = KitchenMaterial.enamel(tint: HexColor(0xE9ECEF))
        let inside = KitchenMaterial.ceramic(tint: HexColor(0xF4F1E8))
        let m0 = C.microwaveIn.to - 0.008, m1 = C.microwaveOut.from + 0.008
        // Wide enough inside for the turntable's glass (134 round, swinging 26 either way) to turn clear of its sides.
        let half = 176.0
        for s in [-1.0, 1.0] {
            K.run(&b, "microwave", enamel, kit: kit, from: m0, to: m1, lateral: s * (half + 13), width: 26, height: 180,
                  base: -Float(C.floor), fromWorktop: false, corner: 6)
        }
        K.run(&b, "microwave", enamel, kit: kit, from: m0, to: m1, lateral: 0, width: Float(half * 2 + 52), height: 22,
              base: 150, corner: 8)
        K.run(&b, "microwaveLamp", KitchenMaterial.unlit(K.warmGlow), kit: kit, from: (m0 + m1) / 2 - 0.006,
              to: (m0 + m1) / 2 + 0.006, lateral: 0, width: 60, height: 1, base: 149.2)
        // Its floor out to the sides, round the road.
        let floorKeep = CookoutKit.segments(kit, in: [(m0, C.turntable.from), (C.turntable.to, m1)])
        for s in [-1.0, 1.0] {
            kit.root.addChild(CookoutKit.slab(kit, segments: floorKeep, inner: s * (rail - 2), outer: s * half,
                                              drop: 0.4, top: inside, side: enamel))
        }
        K.run(&b, "cavity", inside, kit: kit, from: C.turntable.from - 0.002, to: C.turntable.to + 0.002, lateral: 0,
              width: Float(half * 2), height: 4, base: -14)
        let ringAt = kit.roadPoint(at: C.turntableMiddle, lateral: 0, up: -9)
        b.add("roller", KitchenMaterial.matteFood(KitchenPalette.castIron.mixed(with: KitchenPalette.chalk, amount: 0.4))) { g in
            g.torus(major: 70, minor: 3, segments: 32, sides: 6,
                    place: RaceGeometry.Place(at: ringAt, turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        let doorAt = kit.roadPoint(at: m0, lateral: -(half + 26))
        let doorTurn = kit.roadTurn(at: m0)
        b.add("door", KitchenMaterial.enamel(tint: HexColor(0xE9ECEF))) { g in
            g.box([190, 170, 14], corner: 8,
                  place: RaceGeometry.Place(at: doorAt + [0, 85 - Float(C.floor), 0] + doorTurn.act([-95, 0, -10]), turn: doorTurn))
        }
        b.add("doorGlass", KitchenMaterial.glazedFood(HexColor(0x3B4458))) { g in
            g.box([140, 110, 15], corner: 6,
                  place: RaceGeometry.Place(at: doorAt + [0, 90 - Float(C.floor), 0] + doorTurn.act([-100, 0, -10]), turn: doorTurn))
        }
        K.pool(kit, at: C.turntableMiddle, lateral: 0, size: 260, colour: K.warmGlow, strength: 0.4)

        // The oven's front along the open side: its door below the road's edge, the control panel beside the road
        // with the clock glowing in it.
        let ovenBody = KitchenMaterial.enamel(tint: HexColor(0x3A3E46))
        K.run(&b, "oven", ovenBody, kit: kit, from: C.oven.from, to: C.oven.to, lateral: -(rail + 50), width: 90,
              height: 80, base: 0, corner: 6)
        // On the panel's face toward the road.
        let clockAt = kit.roadPoint(at: C.clock.at, lateral: -(rail + 4.5), up: 44)
        let clockTurn = kit.roadTurn(at: C.clock.at)
        let face = clockTurn.act([0, 0, 1])
        b.add("clockGlass", KitchenMaterial.glazedFood(HexColor(0x1F242C))) { g in
            g.box([110, 40, 4], corner: 4, place: RaceGeometry.Place(at: clockAt, turn: clockTurn))
        }
        // The display: four short bars and two dots (no numbers), glowing.
        b.add("clockGlow", KitchenMaterial.unlit(K.clockGlow)) { g in
            for (n, x) in [-36.0, -18.0, 18.0, 36.0].enumerated() {
                g.box([12, 22 - Float(n % 2) * 6, 1.2], segments: 1,
                      place: RaceGeometry.Place(at: clockAt + face * 2.2 + clockTurn.act([Float(x), 0, 0]), turn: clockTurn))
            }
            for y in [-5.0, 5.0] {
                g.box([3, 3, 1.2], segments: 1,
                      place: RaceGeometry.Place(at: clockAt + face * 2.2 + [0, Float(y), 0], turn: clockTurn))
            }
        }
        K.pool(kit, at: C.clock.at, lateral: -40, size: 240, colour: K.clockGlow, strength: 0.3)
        // The tipped glass the milk came from, and the puddle on the oven's front.
        let glassAt = kit.roadPoint(at: C.milk.from - 0.004, lateral: -(rail + 30))
        b.add("glass", KitchenMaterial.glazedFood(HexColor(0xE8F0F2), opacity: profile.transparency ? 0.75 : 1)) { g in
            g.cylinder(radius: 34, height: 110, segments: 18,
                       place: RaceGeometry.Place(at: glassAt + [0, 34, 0], turn: kit.roadTurn(at: C.milk.from)
                           * simd_quatf(angle: .pi / 2, axis: [0, 0, 1])))
        }
        kit.root.addChild(RaceSpill.road(kit, from: C.milk.from - 0.003, to: C.milk.to + 0.003, halfWidth: 72,
                                         lateral: -4, kind: .milk, seed: 7, reach: kit.scene.track.halfWidth + 8))

        // The cat, curled up asleep on the counter inside the hairpin: a round body, its head tucked on its paws,
        // ears up, its tail wrapped round. Still.
        let side = K.inside(kit, at: C.cat)
        var catAt = kit.roadPoint(at: C.cat, lateral: side * 290)
        catAt.y = 0.5
        let catTurn = kit.roadTurn(at: C.cat) * simd_quatf(angle: side > 0 ? 0.4 : -0.4 + .pi, axis: [0, 1, 0])
        let fur = KitchenMaterial.matteFood(HexColor(0x9A928A))
        let furDark = KitchenMaterial.matteFood(HexColor(0x6E665F))
        let chest = KitchenMaterial.matteFood(HexColor(0xEDE4D6))
        func at(_ v: SIMD3<Float>) -> SIMD3<Float> { catAt + catTurn.act(v) }
        b.add("fur", fur) { g in
            g.sphere(radius: 1, segments: 24, rings: 14, place: RaceGeometry.Place(at: at([0, 70, 0]), turn: catTurn,
                                                                                  scale: [150, 72, 115]))
            g.sphere(radius: 1, segments: 20, rings: 12, place: RaceGeometry.Place(at: at([105, 62, 40]), turn: catTurn,
                                                                                  scale: [58, 50, 54]))
        }
        b.add("chest", chest) { g in
            g.sphere(radius: 1, segments: 16, rings: 10, place: RaceGeometry.Place(at: at([120, 36, 70]), turn: catTurn,
                                                                                  scale: [44, 26, 34]))
        }
        b.add("furDark", furDark) { g in
            // Ears.
            for z: Float in [18, 62] {
                g.cone(radius: 16, height: 34, segments: 12,
                       place: RaceGeometry.Place(at: at([112, 106, z]), turn: catTurn * simd_quatf(angle: -0.2, axis: [0, 0, 1])))
            }
            // Stripes over the back.
            for k in 0..<4 {
                let x = Float(k) * 40 - 70
                g.torus(major: 74, minor: 6, sweep: 1.6, segments: 12, sides: 5,
                        place: RaceGeometry.Place(at: at([x, 70, 0]),
                                                  turn: catTurn * simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
                                                      * simd_quatf(angle: .pi / 2, axis: [0, 0, 1]),
                                                  scale: [1, 1, 1.6]))
            }
            // The tail wrapped round the front.
            g.tube((0..<12).map { k -> SIMD3<Float> in
                let a = Float(k) / 11 * 2.6 - 0.4
                return at([cos(a) * 150, 14, sin(a) * 120])
            }, radius: 14, sides: 8)
        }
        let catShadow = KitchenProps.contactShadow(radius: 190)
        catShadow.position = catAt + [0, 0.3, 0]
        kit.root.addChild(catShadow)

        // The milk carton by the home straight (it tips over when the event comes on), and the milk once it has.
        let holder = Entity()
        let body = Entity()
        var cb = RaceBatch()
        cb.add("carton", KitchenMaterial.matteFood(KitchenPalette.chalk)) { g in
            g.box([90, 220, 90], corner: 4, place: RaceGeometry.Place(at: [0, 110, -45]))
            g.box([64, 64, 90], corner: 3,
                  place: RaceGeometry.Place(at: [0, 236, -45], turn: simd_quatf(angle: .pi / 4, axis: [0, 0, 1])))
        }
        cb.add("cartonBand", KitchenMaterial.matteFood(HexColor(0x8FA9BF))) { g in
            g.box([91, 60, 91], corner: 4, place: RaceGeometry.Place(at: [0, 150, -45]))
        }
        body.addChild(cb.entity(name: "carton"))
        holder.addChild(body)
        let spreadMid = (C.spread.from + C.spread.to) / 2
        let cartonSide = -K.inside(kit, at: spreadMid)
        // Far enough out that, lying down, its spout just reaches the rail.
        var cartonAt = kit.roadPoint(at: spreadMid, lateral: cartonSide * (rail + 250))
        cartonAt.y = 0.5
        holder.position = cartonAt
        holder.orientation = kit.roadTurn(at: spreadMid) * simd_quatf(angle: cartonSide > 0 ? 0 : .pi, axis: [0, 1, 0])
        kit.root.addChild(holder)
        carton = body
        let milk = RaceSpill.road(kit, from: C.spread.from, to: C.spread.to, halfWidth: 66, lateral: 0, kind: .milk,
                                  seed: 19)
        kit.root.addChild(milk)
        Race3DScene.setEnabled(milk, false)
        spread = milk
        kit.root.addChild(b.entity(name: "counter"))
    }

    override func platform(_ raft: RaceSceneCourse.Raft, kit: RaceSceneKit) -> Entity? {
        guard raft.platform.look == MidnightSnackCup.Look.turntable else { return nil }
        // The glass turntable: a pale glass plate with a raised rim and moulded ribs underneath, turning.
        let root = Entity()
        let spin = Entity()
        spin.name = "spin"
        var b = RaceBatch()
        let see = GraphicsSettings.profile.transparency
        b.add("glass", KitchenMaterial.glazedFood(HexColor(0xDCEAF0), opacity: see ? 0.82 : 1)) { g in
            g.cylinder(radius: 134, height: 5, segments: 40, place: RaceGeometry.Place(at: [0, -2.5, 0]))
        }
        b.add("rim", KitchenMaterial.glazedFood(HexColor(0xC9DCE6))) { g in
            g.torus(major: 131, minor: 4, segments: 40, sides: 6,
                    place: RaceGeometry.Place(at: [0, 0.5, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi
                g.box([200, 1, 4], segments: 1,
                      place: RaceGeometry.Place(at: [0, -5.5, 0], turn: simd_quatf(angle: a, axis: [0, 1, 0])))
            }
        }
        spin.addChild(b.entity(name: "turntable"))
        root.addChild(spin)
        turntable = spin
        return root
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handCookie:
            var b = RaceBatch()
            b.add("cookie", KitchenMaterial.matteFood(KitchenPalette.cookie)) { g in
                g.cylinder(radius: 30, height: 8, segments: 18, place: RaceGeometry.Place(at: [0, 30, 0],
                                                                                          turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            }
            b.add("chips", KitchenMaterial.matteFood(KitchenPalette.chocolate)) { g in
                for (x, y) in [(-10.0, 38.0), (8, 26), (12, 42), (-4, 20)] {
                    g.sphere(radius: 3.5, segments: 6, rings: 4, place: RaceGeometry.Place(at: [Float(x), Float(y), 4.5]))
                }
            }
            return MidnightKit.hand(holding: b.entity(name: "cookie"), grip: 30, radius: 6)
        case L.handMug:
            var b = RaceBatch()
            b.add("mug", KitchenMaterial.ceramic(tint: KitchenPalette.glazes[1].mixed(with: KitchenPalette.ceramic, amount: 0.3))) { g in
                g.lathe([[0, 0], [30, 0], [32, 70], [28, 70], [26, 6], [0, 6]], segments: 24)
                g.torus(major: 16, minor: 4.5, sweep: 3.4, segments: 12, sides: 6,
                        place: RaceGeometry.Place(at: [33, 36, 0], turn: simd_quatf(angle: 0, axis: [0, 1, 0])))
            }
            b.add("cocoa", KitchenMaterial.glazedFood(KitchenPalette.chocolate.mixed(with: KitchenPalette.syrup, amount: 0.3))) { g in
                g.cylinder(radius: 26, height: 2, segments: 20, place: RaceGeometry.Place(at: [0, 60, 0]))
            }
            return MidnightKit.hand(holding: b.entity(name: "mug"), grip: 40, radius: 31)
        case L.towel:
            var b = RaceBatch()
            b.add("towel", KitchenMaterial.gingham(check: KitchenPalette.ginghamBlue, repeats: 2)) { g in
                g.box([60, 14, 150], corner: 6, place: RaceGeometry.Place(at: [0, 7, 0]))
            }
            return MidnightKit.hand(holding: b.entity(name: "towel"), grip: 10, radius: 30)
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase, through: Double,
                          time: Double) -> Bool {
        typealias L = MidnightSnackCup.Look
        switch trap.hazard.look {
        case L.handCookie, L.towel:
            MidnightKit.sweep(object, trap: trap, phase: phase, through: through, time: time)
        case L.handMug:
            MidnightKit.lower(object, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        // The turntable turns, a revolution every seven seconds of race time.
        turntable?.orientation = simd_quatf(angle: Float(time / 7 * 2 * .pi), axis: [0, 1, 0])
        let on = events.isOn(C.carton)
        if let spread, spread.isEnabled != on { Race3DScene.setEnabled(spread, on) }
        let dt = lastTime.map { max(0, min(0.1, displayTime - $0)) } ?? 0
        lastTime = displayTime
        let target: Float = on ? 1 : 0
        if tipped != target {
            tipped = on ? min(1, tipped + Float(dt) * 2.4) : 0
            carton?.orientation = simd_quatf(angle: -tipped * tipped * .pi / 2, axis: [1, 0, 0])
        }
    }
}
#endif
