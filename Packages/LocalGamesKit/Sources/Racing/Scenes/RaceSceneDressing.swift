#if os(iOS)
import Foundation
import UIKit
import RealityKit
import AppUI
import RealtimeKit

/// What a scene track's road is, segment by segment (`RaceSceneWorld3D` works it out once): the surface, whether it
/// is a gap, how each side ends and how deep an open side is drawn.
struct RaceRoadPlan {
    let looks: [RaceScene.Surface.Look]
    let gaps: [Bool]
    let thickness: [Double?]
    let left: [RaceScene.Edge]
    let right: [RaceScene.Edge]
    /// The road's height at each point (nil on a flat scene).
    let heights: [Float]?

    var count: Int { looks.count }

    func edge(_ i: Int, _ side: Double) -> RaceScene.Edge { side < 0 ? left[i] : right[i] }
    /// Segment `i` has a verge and a rail on `side`.
    func walled(_ i: Int, _ side: Double) -> Bool { !gaps[i] && edge(i, side) == .wall }
    /// Segment `i` drops away on `side`.
    func open(_ i: Int, _ side: Double) -> Bool { !gaps[i] && edge(i, side) == .open }
    /// Segment `i` is up off the worktop.
    func raised(_ i: Int) -> Bool {
        let n = count
        return (heights?[i] ?? 0) > 0.5 || (heights?[(i + 1) % n] ?? 0) > 0.5
    }
}

/// The finish along a scene track's road, shared by every scene (docs/ART_DIRECTION.md 8, Racing polish plan):
///
/// - a low rounded trim where the road meets its verge, in what that stretch is made of (a darker wood bead on the
///   worktop, a glaze band on china, a rolled rim on steel, a stitched hem on cloth, garden edging on the lawn),
///   so the edge of the road is a finished edge and not a seam;
/// - a rounded lip along every open edge, overhanging its sheer side a little, so the drop catches the light;
/// - rounded rails (a body and a capped top) instead of flat boards, in wood, steel, glaze or moulded plastic;
/// - soft contact shade along the foot of every rail and every sheer side, so the road sits on the worktop;
/// - crumbs, peas, herb leaves and salt on the verges (water droplets on steel and china, ash by the grill, clover,
///   daisies and pebbles on the lawn), mostly drifted against the rail and the road's edge, with small spills here
///   and there.
///
/// All of it is merged per material (a few draws for the whole lap), casts no shadows and is built once. The
/// scatter thins with `GraphicsProfile.propDensity`. Visual only: nothing here is something a kart touches.
@MainActor
enum RaceSceneDressing {
    /// How wide the rounded rails are (outward from the wall's inner face, where the karts stop).
    static let railWidth: Float = 5

    // MARK: Edges and rails

    /// The trims, lips, rails and contact shade for the whole lap. `groundY` is the height of the ground round the
    /// road (the worktop or the yard), where the sheer sides' shade lies.
    static func edges(_ f: RaceTrackPieces.Frame, plan: RaceRoadPlan, theme: RaceTheme, groundY: Float) -> Entity {
        let n = f.count
        let root = Entity()
        root.name = "sceneEdges"
        guard n >= 3, plan.count == n else { return root }
        let top = Race3DScene.deckTop
        let hw = Float(f.halfWidth)
        let wall = Float(RaceTrackShape.railInner(halfWidth: f.halfWidth))
        var batch = RaceBatch()

        /// A section for the right side, mirrored for the left (negated and reversed, so it still runs left to
        /// right and its faces point out).
        func sided(_ right: [SIMD2<Float>], _ side: Double) -> [SIMD2<Float>] {
            side > 0 ? right : right.reversed().map { SIMD2<Float>(-$0.x, $0.y) }
        }
        let trim: [SIMD2<Float>] = [[hw - 4, top + 0.02], [hw - 2.6, top + 0.5], [hw - 1, top + 0.72],
                                    [hw + 1, top + 0.72], [hw + 2.6, top + 0.42], [hw + 4, top - 0.28]]
        let lip: [SIMD2<Float>] = [[hw - 4, top + 0.02], [hw - 2.4, top + 0.5], [hw - 0.6, top + 0.62],
                                   [hw + 0.5, top + 0.1], [hw + 0.8, top - 0.8], [hw + 0.8, top - 1.8]]
        let w = railWidth
        let rail: [SIMD2<Float>] = [[wall, top - 0.3], [wall, top + 6], [wall + 0.6, top + 8.1], [wall + 1.6, top + 9.1],
                                    [wall + w - 1.6, top + 9.1], [wall + w - 0.6, top + 8.1], [wall + w, top + 6],
                                    [wall + w, 0]]

        for look in Set(plan.looks) {
            let finish = trimMaterial(look, theme: theme)
            let railFinish = railMaterial(look)
            for side in [-1.0, 1.0] {
                batch.add("trim-\(look.rawValue)", finish) { g in
                    RaceTrackPieces.sweep(&g, f, keep: { plan.looks[$0] == look && plan.walled($0, side) }) { _ in
                        sided(trim, side)
                    }
                    RaceTrackPieces.sweep(&g, f, keep: { plan.looks[$0] == look && plan.open($0, side) }) { _ in
                        sided(lip, side)
                    }
                }
                batch.add("rail-\(railKey(look))", railFinish) { g in
                    RaceTrackPieces.sweep(&g, f, keep: { plan.looks[$0] == look && plan.walled($0, side) }) { _ in
                        sided(rail, side)
                    }
                }
            }
        }

        // Contact shade: along the foot of every rail on the verge, and along the foot of every sheer side down at
        // the ground (open sides drawn to the ground, and raised stretches with walls). The shade is symmetric and
        // darkest at its middle, so each strip puts the middle on the seam and stops just past it, where the wall
        // hides the rest (whichever way the texture's v runs).
        if let shade = edgeShade() {
            let strength = min(0.5, GraphicsSettings.profile.contactShadowOpacity * 1.6)
            let reach: Float = 18
            /// v for a point `d` from the seam (negative: on the wall's side).
            func v(_ d: Float) -> Float { 0.5 + d / (2 * reach) }
            batch.add("contact", KitchenMaterial.unlitTexture(shade, opacity: strength, key: "race-scene-edge-shade")) { g in
                for side in [-1.0, 1.0] {
                    let s = Float(side)
                    // Inward from the rail's foot, across the verge.
                    strip(&g, f, from: s * (wall - reach), to: s * (wall + 3), v: (v(reach), v(-3)), y: top - 0.2,
                          followHills: true) { plan.walled($0, side) }
                    strip(&g, f, from: s * (hw - 3), to: s * (hw + reach), v: (v(-3), v(reach)), y: groundY,
                          followHills: false) { plan.open($0, side) && plan.thickness[$0] == nil }
                    strip(&g, f, from: s * (wall + w - 3), to: s * (wall + w + reach), v: (v(-3), v(reach)),
                          y: groundY, followHills: false) { plan.walled($0, side) && plan.raised($0) }
                }
            }
        }
        batch.add(to: root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A flat strip from lateral `from` to `to` at height `y` (plus the road's height when `followHills`), its
    /// texture's v running from `v.0` to `v.1` across, on the segments `keep` accepts.
    private static func strip(_ g: inout RaceGeometry, _ f: RaceTrackPieces.Frame, from: Float, to: Float,
                              v: (Float, Float), y: Float, followHills: Bool, keep: (Int) -> Bool) {
        let n = f.count
        for i in 0..<n where keep(i) {
            let j = (i + 1) % n
            func at(_ k: Int, _ lateral: Float) -> SIMD3<Float> {
                Race3DScene.world(f.points[k] + f.rights[k] * Double(lateral), y: y + (followHills ? f.hill(k) : 0))
            }
            let up = SIMD3<Float>(0, 1, 0)
            g.append([at(i, from), at(i, to), at(j, to), at(j, from)], [up, up, up, up],
                     [[0, v.0], [0, v.1], [1, v.1], [1, v.0]], [0, 1, 2, 0, 2, 3])
        }
    }

    /// A soft warm-brown shade, darkest along the middle row (v = 0.5) with a long soft tail, clear at both edges.
    private static func edgeShade() -> TextureResource? {
        KitchenTextures.cached("race-scene-edge-shade") { ctx, s in
            let c = KitchenPalette.contact
            let steps = 64
            for k in 0..<steps {
                let t = abs((CGFloat(k) + 0.5) / CGFloat(steps) - 0.5) * 2
                let alpha = 0.7 * exp(-t * t / 0.02) + 0.3 * (1 - t) * (1 - t)
                ctx.setFillColor(c.uiColor(alpha: alpha).cgColor)
                ctx.fill(CGRect(x: 0, y: CGFloat(k) / CGFloat(steps) * s, width: s, height: s / CGFloat(steps) + 1))
            }
        }
    }

    /// The trim along the road's edge on a stretch made of `look`: the same stuff finished, never a player colour.
    static func trimMaterial(_ look: RaceScene.Surface.Look, theme: RaceTheme) -> any RealityKit.Material {
        let muted = { (i: Int) in KitchenPalette.glazes[i].mixed(with: KitchenPalette.ceramic, amount: 0.35) }
        switch look {
        case .deck: return KitchenMaterial.matteFood(RaceTrackLook.icing)
        case .wood: return KitchenMaterial.wood(.dark)
        case .board: return KitchenMaterial.wood(.light)
        case .paper: return KitchenMaterial.matteFood(KitchenPalette.woodRaw.mixed(with: KitchenPalette.woodDark,
                                                                                    amount: 0.3))
        case .cloth: return KitchenMaterial.matteFood(KitchenPalette.ginghamCheck.mixed(with: KitchenPalette.linen,
                                                                                         amount: 0.45))
        case .grass: return KitchenMaterial.stoneware(pot: true)
        case .plastic: return KitchenMaterial.toyPaint(RaceSceneKit.colour(.plastic, theme: theme)
            .mixed(with: KitchenPalette.chalk, amount: 0.45))
        case .steel, .foil: return KitchenMaterial.steel
        case .ceramic: return KitchenMaterial.ceramic(tint: muted(1))
        case .grate: return KitchenMaterial.enamel(tint: KitchenPalette.castIron.mixed(with: KitchenPalette.steelBrushed,
                                                                                         amount: 0.2))
        case .suds: return KitchenMaterial.ceramic(tint: KitchenPalette.chalk)
        case .gravy: return KitchenMaterial.glazedFood(KitchenPalette.syrup.mixed(with: KitchenPalette.chocolate,
                                                                                   amount: 0.4))
        case .iceCream: return KitchenMaterial.matteFood(KitchenPalette.cookie)
        // A fridge shelf's moulded white lip; the freezer drawer's frosted edge; a puddle's own rim; a cardboard box.
        case .frost: return KitchenMaterial.ceramic(tint: KitchenPalette.chalk)
        case .snow: return KitchenMaterial.matteFood(RaceSurfacePatterns.base(.snow))
        case .milk: return KitchenMaterial.glazedFood(RaceSurfacePatterns.base(.milk))
        case .cereal: return KitchenMaterial.matteFood(KitchenPalette.woodRaw.mixed(with: KitchenPalette.chalk, amount: 0.3))
        // A drift of flour's soft edge; dough's rolled edge; a run of icing; the sprinkles' cream; the rack's frame.
        case .flour: return KitchenMaterial.matteFood(KitchenPalette.chalk)
        case .dough: return KitchenMaterial.matteFood(BakeSaleSurfaces.base(.dough).mixed(with: KitchenPalette.crust,
                                                                                         amount: 0.3))
        case .icing: return KitchenMaterial.glazedFood(BakeSaleSurfaces.base(.icing))
        case .sprinkles: return KitchenMaterial.glazedFood(BakeSaleSurfaces.base(.sprinkles))
        case .rack: return KitchenMaterial.steel
        }
    }

    /// Which rail a stretch made of `look` has (stretches that share one share its geometry's draw).
    private static func railKey(_ look: RaceScene.Surface.Look) -> String {
        switch look {
        case .steel, .foil, .grate, .rack: return "steel"
        case .ceramic, .suds, .frost, .snow, .milk: return "glaze"
        case .plastic: return "plastic"
        default: return "wood"
        }
    }

    private static func railMaterial(_ look: RaceScene.Surface.Look) -> any RealityKit.Material {
        switch railKey(look) {
        case "steel": return KitchenMaterial.steelBrushed
        case "glaze": return KitchenMaterial.ceramic(tint: KitchenPalette.cabinetCream)
        case "plastic": return KitchenMaterial.toyPaint(KitchenPalette.chalk)
        default: return KitchenMaterial.wood(.dark)
        }
    }

    // MARK: Along the road

    /// A strip of road surface from lateral `from` to `to` at height `y` (plus the road's height), on the segments
    /// `keep` accepts, whose texture runs along the road: u is the distance along it over `length`, v goes 0 to 1
    /// across. For surfaces laid along the travel (a mown path's mower bands and tyre lines).
    static func alongStrip(_ f: RaceTrackPieces.Frame, from: Double, to: Double, y: Float, length: Float,
                           keep: (Int) -> Bool) -> MeshResource? {
        let n = f.count
        guard n >= 3 else { return nil }
        var g = RaceGeometry()
        let up = SIMD3<Float>(0, 1, 0)
        for i in 0..<n where keep(i) {
            let j = (i + 1) % n
            let ui = Float(f.along[i]) / length
            let uj = Float(j == 0 ? f.lap : f.along[j]) / length
            func at(_ k: Int, _ lateral: Double) -> SIMD3<Float> {
                Race3DScene.world(f.points[k] + f.rights[k] * lateral, y: y + f.hill(k))
            }
            g.append([at(i, from), at(i, to), at(j, to), at(j, from)], [up, up, up, up],
                     [[ui, 0], [ui, 1], [uj, 1], [uj, 0]], [0, 1, 2, 0, 2, 3])
        }
        return g.resource()
    }

    // MARK: Verge scatter

    private enum Bit: CaseIterable {
        case crumb, cookie, pea, herb, salt, droplet, ash, charcoal, clover, daisy, pebble, tuft
    }

    /// What lies on a verge of `look`, by weight.
    private static func bits(for look: RaceScene.Surface.Look) -> [(Bit, Double)] {
        switch look {
        case .wood, .board, .deck, .paper:
            return [(.crumb, 0.38), (.cookie, 0.24), (.pea, 0.1), (.herb, 0.16), (.salt, 0.12)]
        case .cloth:
            return [(.crumb, 0.38), (.cookie, 0.26), (.pea, 0.1), (.herb, 0.12), (.salt, 0.14)]
        case .steel, .foil, .ceramic, .plastic:
            return [(.droplet, 0.45), (.crumb, 0.22), (.herb, 0.15), (.pea, 0.18)]
        case .grate:
            return [(.ash, 0.55), (.charcoal, 0.45)]
        case .grass:
            return [(.tuft, 0.55), (.clover, 0.2), (.daisy, 0.1), (.pebble, 0.15)]
        case .suds, .gravy, .iceCream:
            return [(.droplet, 0.5), (.crumb, 0.5)]
        case .frost, .snow, .milk:
            return [(.droplet, 0.55), (.salt, 0.45)]
        case .cereal:
            return [(.crumb, 0.45), (.cookie, 0.35), (.salt, 0.2)]
        case .flour, .dough:
            return [(.salt, 0.45), (.crumb, 0.35), (.cookie, 0.2)]
        case .icing, .sprinkles:
            return [(.droplet, 0.35), (.crumb, 0.35), (.salt, 0.3)]
        case .rack:
            return [(.crumb, 0.6), (.cookie, 0.4)]
        }
    }

    /// The verge scatter for the whole lap, merged per material. `inner` is where the verge starts across from the
    /// centreline (the road's edge on a scene; the slab's edge on a classic circuit) and `surface` its height
    /// (the scene's verge by default; the cloth on a classic circuit). `spills` is the share of bits that come
    /// with a little spill of more of the same round them.
    static func scatter(_ f: RaceTrackPieces.Frame, plan: RaceRoadPlan, seed: Int, density: Double,
                        inner: Float? = nil, surface: Float? = nil, spills: Double = 0.07) -> Entity {
        let root = Entity()
        root.name = "sceneVerge"
        let n = f.count
        guard n >= 3, plan.count == n, density > 0 else { return root }
        let top = surface ?? (Race3DScene.deckTop - 0.3)
        let hw = inner ?? Float(f.halfWidth)
        let wall = Float(RaceTrackShape.railInner(halfWidth: f.halfWidth))
        let span = wall - hw - 12
        guard span > 8 else { return root }
        var rng = TrackRandom(seed: UInt64(bitPattern: Int64(seed) &* 0x2545_F491 &+ 0x51CE))
        var batch = RaceBatch()
        let chance = 0.5 * min(max(density, 0), 1)

        func put(_ bit: Bit, at p: Vec2, y: Float, size: Float, turn: Float) {
            let spin = simd_quatf(angle: turn, axis: [0, 1, 0])
            switch bit {
            case .crumb, .cookie, .charcoal:
                let h = size * 0.5
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y + h / 2 - 0.1), turn: spin)
                let key = bit == .crumb ? "crumb" : (bit == .cookie ? "cookie" : "charcoal")
                batch.add(key, material(bit)) { $0.box([size, h, size * 0.75], corner: min(0.7, h * 0.45), segments: 1,
                                                       place: place) }
            case .pea:
                batch.add("pea", material(bit)) {
                    $0.sphere(radius: size, segments: 8, rings: 6,
                              place: RaceGeometry.Place(at: Race3DScene.world(p, y: y + size * 0.92)))
                }
            case .herb:
                // A small leaf lying flat, a little curled.
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y + 0.25), turn: spin,
                                               scale: [size * 1.6, 0.35, size * 0.7])
                batch.add("herb", material(bit)) { $0.sphere(radius: 1, segments: 8, rings: 4, place: place) }
            case .salt:
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y + size * 0.3),
                                               turn: spin * simd_quatf(angle: 0.6, axis: [1, 0, 0]))
                batch.add("salt", material(bit)) { $0.box([size * 0.6, size * 0.6, size * 0.6], place: place) }
            case .droplet:
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y - size * 0.25), turn: spin,
                                               scale: [size * 1.3, size * 0.55, size])
                batch.add("droplet", material(bit)) { $0.sphere(radius: 1, segments: 10, rings: 6, place: place) }
            case .ash:
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y + 0.2), turn: spin,
                                               scale: [size * 1.4, 0.3, size])
                batch.add("ash", material(bit)) { $0.sphere(radius: 1, segments: 7, rings: 3, place: place) }
            case .clover:
                // Three round leaves.
                for k in 0..<3 {
                    let a = turn + Float(k) * 2.094
                    let at = p + Vec2(Double(cos(a) * size * 0.6), Double(sin(a) * size * 0.6))
                    let place = RaceGeometry.Place(at: Race3DScene.world(at, y: y + 0.5),
                                                   scale: [size * 0.6, 0.35, size * 0.6])
                    batch.add("clover", material(bit)) { $0.sphere(radius: 1, segments: 7, rings: 3, place: place) }
                }
            case .daisy:
                let petals = RaceGeometry.Place(at: Race3DScene.world(p, y: y + 0.6), scale: [size, 0.3, size])
                batch.add("daisy", material(bit)) { $0.cylinder(radius: 1, height: 1, segments: 10, place: petals) }
                let middle = RaceGeometry.Place(at: Race3DScene.world(p, y: y + 0.85), scale: [size * 0.4, 0.5, size * 0.4])
                batch.add("daisyMiddle", KitchenMaterial.matteFood(KitchenPalette.butter)) {
                    $0.sphere(radius: 1, segments: 8, rings: 4, place: middle)
                }
            case .tuft:
                // A tuft of long grass: a few blades leaning out from one root, standing well up off the rough.
                let tall = size * 2.6
                batch.add(Int(turn * 10) % 2 == 0 ? "tuftDark" : "tuftLight",
                          Int(turn * 10) % 2 == 0 ? KitchenMaterial.matteFood(KitchenPalette.felt.mixed(with: KitchenPalette.leaf, amount: 0.35))
                              : KitchenMaterial.matteFood(KitchenPalette.leaf.mixed(with: KitchenPalette.felt, amount: 0.2))) { g in
                    for blade in 0..<4 {
                        let lean = simd_quatf(angle: turn + Float(blade) * 1.6, axis: [0, 1, 0])
                            * simd_quatf(angle: 0.32, axis: [1, 0, 0])
                        let root = Race3DScene.world(p, y: y)
                        g.cone(radius: size * 0.45, height: tall, segments: 5,
                               place: RaceGeometry.Place(at: root + lean.act([0, tall / 2, 0]), turn: lean))
                    }
                }
            case .pebble:
                let place = RaceGeometry.Place(at: Race3DScene.world(p, y: y + size * 0.2), turn: spin,
                                               scale: [size * 1.2, size * 0.55, size])
                batch.add("pebble", material(bit)) { $0.sphere(radius: 1, segments: 8, rings: 5, place: place) }
            }
        }

        func pick(_ table: [(Bit, Double)], _ roll: Double) -> Bit {
            var acc = 0.0
            for (bit, weight) in table {
                acc += weight
                if roll < acc { return bit }
            }
            return table.last?.0 ?? .crumb
        }

        func size(of bit: Bit, _ roll: Double) -> Float {
            switch bit {
            case .pea: return Float(2.2 + roll * 0.8)
            case .salt: return Float(1.4 + roll * 0.8)
            case .droplet: return Float(1.8 + roll * 2.6)
            case .daisy: return Float(2 + roll)
            case .clover: return Float(2.2 + roll * 1.2)
            case .tuft: return Float(2.4 + roll * 1.6)
            case .herb: return Float(2.4 + roll * 2)
            default: return Float(2.2 + roll * 3.2)
            }
        }

        for i in 0..<n {
            let j = (i + 1) % n
            let length = f.points[i].distance(to: f.points[j])
            guard length > 1e-3 else { continue }
            let forward = (f.points[j] - f.points[i]) * (1 / length)
            let table = bits(for: plan.looks[i])
            // The rough beside a mown path is thick with tufts, so it reads as rough from the chase camera.
            let lookChance = plan.looks[i] == .grass ? min(0.95, chance * 1.8) : chance
            for side in [-1.0, 1.0] where plan.walled(i, side) {
                var d = 0.0
                while d < length {
                    defer { d += 11 }
                    let roll = rng.unit(), along = rng.unit(), across = rng.unit(), kind = rng.unit(), big = rng.unit()
                    let turn = Float(rng.unit() * 2 * .pi)
                    guard roll < lookChance else { continue }
                    // Most drift against the rail; the rest lie just off the road's edge.
                    let againstRail = across < 0.6
                    let t = againstRail ? across / 0.6 : (across - 0.6) / 0.4
                    let lateral = againstRail ? wall - 4 - Float(t * t) * span * 0.45
                        : hw + 7 + Float(t * t) * span * 0.5
                    let a = d + along * 11
                    let base = f.points[i] + forward * a
                    let right = f.rights[i]
                    let hill = f.hill(i) + (f.hill(j) - f.hill(i)) * Float(min(1, a / length))
                    let bit = pick(table, kind)
                    let p = base + right * (side * Double(lateral))
                    put(bit, at: p, y: top + hill, size: size(of: bit, big), turn: turn)
                    // Now and then a little spill: a few more of the same round it.
                    if big > 1 - spills {
                        for k in 0..<5 {
                            let ang = Double(k) * 1.26 + along * 6
                            let r = 4 + Double(k) * 1.6
                            let q = p + Vec2(cos(ang) * r, sin(ang) * r)
                            put(bit, at: q, y: top + hill, size: size(of: bit, Double(k) / 5) * 0.85,
                                turn: turn + Float(k))
                        }
                    }
                }
            }
        }
        batch.add(to: root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    private static func material(_ bit: Bit) -> any RealityKit.Material {
        switch bit {
        case .crumb: return KitchenMaterial.matteFood(KitchenPalette.crust)
        case .cookie: return KitchenMaterial.matteFood(KitchenPalette.cookie.mixed(with: KitchenPalette.crust, amount: 0.3))
        case .pea: return KitchenMaterial.glazedFood(KitchenPalette.leaf)
        case .herb: return KitchenMaterial.matteFood(KitchenPalette.leaf.mixed(with: KitchenPalette.felt, amount: 0.45))
        case .salt: return KitchenMaterial.matteFood(KitchenPalette.chalk)
        case .droplet: return KitchenMaterial.glazedFood(KitchenPalette.windowSky.mixed(with: KitchenPalette.chalk,
                                                                                         amount: 0.5))
        case .ash: return KitchenMaterial.matteFood(KitchenPalette.stone.mixed(with: KitchenPalette.castIron, amount: 0.35))
        case .charcoal: return KitchenMaterial.matteFood(KitchenPalette.castIron)
        case .clover: return KitchenMaterial.matteFood(KitchenPalette.felt.mixed(with: KitchenPalette.leaf, amount: 0.5))
        case .daisy: return KitchenMaterial.matteFood(KitchenPalette.chalk)
        case .tuft: return KitchenMaterial.matteFood(KitchenPalette.felt.mixed(with: KitchenPalette.leaf, amount: 0.35))
        case .pebble: return KitchenMaterial.matteFood(KitchenPalette.stone.mixed(with: KitchenPalette.stoneFleck,
                                                                                   amount: 0.4))
        }
    }

    // MARK: Grounding

    /// Puts a soft contact shadow under `entity` (a child, so it hides and moves with it), sized to its footprint:
    /// what keeps a prop standing on the worktop instead of floating over it. Call once the entity is built.
    @discardableResult
    static func ground(_ entity: Entity, strength: Float? = nil) -> Entity {
        let bounds = entity.visualBounds(relativeTo: entity)
        let extents = bounds.extents
        guard extents.x > 0.5, extents.z > 0.5, extents.x.isFinite, extents.z.isFinite else { return entity }
        // The pool fades well inside the plane, so the plane is a third bigger than the footprint.
        let r = max(extents.x, extents.z) * 0.5 * 1.35
        let shadow = KitchenProps.contactShadow(radius: r, opacity: strength)
        shadow.name = "groundShadow"
        let centre = bounds.center
        shadow.position = [centre.x, bounds.min.y + 0.25, centre.z]
        shadow.scale = [extents.x * 0.5 * 1.35 / r, 1, extents.z * 0.5 * 1.35 / r]
        entity.addChild(shadow)
        return entity
    }
}
#endif
