#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// Spills that look like what they are (the owner: "you drive through syrup and it's really just a different
/// coloured ground"): every patch of something on the road is a pool with an organic outline, never a rectangle or
/// a road-wide band. A pool is domed a little and rises to a soft, raised rim in a darker tone (where a spill is
/// thickest), with a lighter, glossier middle (the thin part the light comes through), lobes and drips breaking its
/// edge, a few drops beside it and long glints along the top. Then each kind has its own touch: fat beads on gravy,
/// ruts and clods in mud, sprinkles and soft lumps in melting ice cream, fizz in lemonade, beads of water round a
/// wet patch, specks of chilli in a sauce.
///
/// Everything is code-built, merged per material (four or five draws a spill), static, and casts no shadows.
/// Visual only: where a kart is slowed or slides is the course's business (`RaceSceneCourse`), not this.
@MainActor
enum RaceSpill {
    enum Kind {
        case gravy, sauce, mud, iceCream, lemonade, water, chocolate, butter
        /// Spilled milk (the Midnight Snack Cup): creamy white, glossy, with ripple rings on it.
        case milk
    }

    /// The tones of a spill: its rim (thick, darker), body and middle (thin, lighter).
    struct Tones {
        var rim: HexColor
        var body: HexColor
        var middle: HexColor
    }

    static func tones(_ kind: Kind, colour: HexColor? = nil) -> Tones {
        switch kind {
        case .gravy:
            let c = colour ?? KitchenPalette.syrup.mixed(with: KitchenPalette.chocolate, amount: 0.45)
            return Tones(rim: c.mixed(with: KitchenPalette.chocolate, amount: 0.5), body: c,
                         middle: c.mixed(with: KitchenPalette.syrup, amount: 0.55))
        case .sauce:
            let c = colour ?? KitchenPalette.tomato
            return Tones(rim: c.mixed(with: KitchenPalette.chocolate, amount: 0.35), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.22))
        case .chocolate:
            let c = colour ?? KitchenPalette.chocolate
            return Tones(rim: c.mixed(with: KitchenPalette.rubber, amount: 0.4), body: c,
                         middle: c.mixed(with: KitchenPalette.syrup, amount: 0.4))
        case .mud:
            let c = colour ?? KitchenPalette.chocolate.mixed(with: KitchenPalette.woodDark, amount: 0.45)
            return Tones(rim: c.mixed(with: KitchenPalette.woodRaw, amount: 0.3), body: c,
                         middle: c.mixed(with: KitchenPalette.rubber, amount: 0.25))
        case .iceCream:
            let c = colour ?? KitchenPalette.glazes[2]
            return Tones(rim: c.mixed(with: KitchenPalette.tomato, amount: 0.18), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.55))
        case .lemonade:
            let c = colour ?? KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.2)
            return Tones(rim: c.mixed(with: KitchenPalette.syrup, amount: 0.3), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.5))
        case .butter:
            let c = colour ?? KitchenPalette.butter
            return Tones(rim: c.mixed(with: KitchenPalette.crust, amount: 0.3), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.45))
        case .milk:
            let c = colour ?? RaceSurfacePatterns.base(.milk)
            return Tones(rim: c.mixed(with: HexColor(0xD9CDB4), amount: 0.35), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.6))
        case .water:
            let c = colour ?? KitchenPalette.windowSky.mixed(with: KitchenPalette.ginghamBlue, amount: 0.18)
            return Tones(rim: c.mixed(with: KitchenPalette.ginghamBlue, amount: 0.2), body: c,
                         middle: c.mixed(with: KitchenPalette.chalk, amount: 0.55))
        }
    }

    /// How tall a kind's rim stands and how much its middle domes (scene units).
    private static func rimHeight(_ kind: Kind) -> Float {
        switch kind {
        case .gravy, .sauce, .chocolate: return 1.5
        case .iceCream: return 1.9
        case .mud: return 1.3
        case .lemonade, .water: return 0.8
        case .milk: return 1.0
        case .butter: return 1.1
        }
    }

    private struct Materials {
        let rim: any RealityKit.Material
        let body: any RealityKit.Material
        let middle: any RealityKit.Material
        let glint: any RealityKit.Material
    }

    private static func materials(_ kind: Kind, _ t: Tones) -> Materials {
        // Water is see-through where the tier draws see-through surfaces; everything else is a thick, opaque gloss.
        let see = GraphicsSettings.profile.transparency
        let glint = KitchenMaterial.glazedFood(KitchenPalette.chalk.mixed(with: t.middle, amount: 0.25))
        switch kind {
        case .mud:
            // A drier crust at the rim, wet in the middle.
            return Materials(rim: KitchenMaterial.matteFood(t.rim), body: KitchenMaterial.glazedFood(t.body),
                             middle: KitchenMaterial.glazedFood(t.middle), glint: glint)
        case .water:
            return Materials(rim: KitchenMaterial.glazedFood(t.rim, opacity: see ? 0.7 : 1),
                             body: KitchenMaterial.glazedFood(t.body, opacity: see ? 0.55 : 1),
                             middle: KitchenMaterial.glazedFood(t.middle, opacity: see ? 0.5 : 1), glint: glint)
        default:
            return Materials(rim: KitchenMaterial.glazedFood(t.rim), body: KitchenMaterial.glazedFood(t.body),
                             middle: KitchenMaterial.glazedFood(t.middle), glint: glint)
        }
    }

    // MARK: Along the road

    /// A spill lying along the road from lap fraction `from` to `to` (`to` may be below `from`, wrapping), about
    /// `halfWidth` either side of `lateral`, its outline wandering in and out and its ends rounded. `lift` is how far
    /// its foot sits over the road (so it never flickers with it). `reach` keeps the drops and lobes within that
    /// far of the centreline (an open edge, where they would hang in the air). One entity; enable or disable it whole.
    static func road(_ kit: RaceSceneKit, from: Double, to: Double, halfWidth: Double, lateral: Double = 0,
                     kind: Kind, colour: HexColor? = nil, seed: Int, lift: Float = 0.3,
                     reach: Double = .infinity) -> Entity {
        let lap = kit.scene.lapLength
        let d0 = (from - floor(from)) * lap
        var d1 = (to - floor(to)) * lap
        if d1 <= d0 { d1 += lap }
        let length = d1 - d0
        let t = tones(kind, colour: colour)
        let m = materials(kind, t)
        var rng = TrackRandom(seed: UInt64(bitPattern: Int64(seed) &* 0x9E37_79B9 &+ 0x5B1))
        let phases = (0..<6).map { _ in rng.unit() * 2 * .pi }
        let h = rimHeight(kind)
        let samples = max(6, Int(length / 7))

        /// The spill's half width at `u` (0 to 1 along it) on side `s`: wandering, rounded off at both ends.
        func width(_ u: Double, _ s: Int) -> Double {
            let p = s < 0 ? 0 : 3
            let wobble = 0.14 * sin(2 * .pi * (2.3 * u) + phases[p]) + 0.09 * sin(2 * .pi * (5.1 * u) + phases[p + 1])
                + 0.05 * sin(2 * .pi * (11.7 * u) + phases[p + 2])
            let end = pow(max(0, sin(.pi * u)), 0.42)
            return halfWidth * (0.86 + wobble) * end
        }
        /// The section across the spill at `u`: (lateral from the spill's middle, height) from left to right, and
        /// which band each edge between them belongs to (0 rim, 1 body, 2 middle).
        func section(_ u: Double) -> [(Double, Float)] {
            let l = width(u, -1), r = width(u, 1)
            let rim = min(4.5, max(l, r) * 0.3)
            return [(-l - 0.8, 0), (-l + rim * 0.35, h * 0.85), (-l + rim, h), (-l * 0.5, h * 0.72), (0, h * 0.8),
                    (r * 0.5, h * 0.72), (r - rim, h), (r - rim * 0.35, h * 0.85), (r + 0.8, 0)]
        }
        let bands = [0, 0, 1, 2, 2, 1, 0, 0]
        func point(_ u: Double, _ across: Double, _ up: Float) -> SIMD3<Float> {
            kit.roadPoint(distance: d0 + u * length, lateral: lateral + across, up: lift + up)
        }

        var batch = RaceBatch()
        let keys = ["rim", "body", "middle"]
        let mats = [m.rim, m.body, m.middle]
        var previous: [SIMD3<Float>] = []
        for k in 0...samples {
            let u = Double(k) / Double(samples)
            let current = section(u).map { point(u, $0.0, $0.1) }
            if !previous.isEmpty {
                for e in 0..<(current.count - 1) {
                    let a = previous[e], b = previous[e + 1], c = current[e + 1], d = current[e]
                    var n = simd_cross(c - a, b - a)
                    if n.y < 0 { n = -n }
                    let length = simd_length(n)
                    n = length > 1e-6 ? n / length : [0, 1, 0]
                    batch.add(keys[bands[e]], mats[bands[e]]) { g in g.quad(a, b, c, d, normal: n) }
                }
            }
            previous = current
        }

        // Lobes over the edge and drops beside it, so the outline is a spill's and not a band's.
        let lobes = max(4, Int(length / 26))
        for k in 0..<lobes {
            let u = 0.06 + 0.88 * rng.unit()
            let s: Double = k % 2 == 0 ? -1 : 1
            let w = width(u, Int(s))
            let r = Float(rng.double(5...11))
            let along = Float(rng.double(1.1...2.2))
            let out = s * (w + Double(r) * 0.15)
            guard abs(lateral + out) + Double(r) <= reach else { continue }
            let at = point(u, out, 0)
            let turn = kit.roadTurn(at: (d0 + u * length) / lap)
            batch.add("rim", m.rim) { g in
                g.sphere(radius: 1, segments: 12, rings: 6,
                         place: RaceGeometry.Place(at: at, turn: turn, scale: [r * along, h * 0.95, r]))
            }
            if rng.unit() < 0.7 {
                let gap = Double(r) + rng.double(4...16)
                guard abs(lateral + s * (w + gap)) + 4 <= reach else { continue }
                let dr = Float(rng.double(1.6...4))
                let drop = point(min(1, max(0, u + rng.double(-0.02...0.02))), s * (w + gap), 0)
                batch.add("body", m.body) { g in
                    g.sphere(radius: 1, segments: 10, rings: 5,
                             place: RaceGeometry.Place(at: drop, scale: [dr * 1.2, h * 0.7, dr]))
                }
            }
        }
        // Glints: long, thin highlights along the top, as a glossy pool catches the kitchen's light.
        if kind != .mud {
            let glints = max(2, Int(length / 45))
            for _ in 0..<glints {
                let u = 0.1 + 0.8 * rng.unit()
                let across = rng.double(-0.5...0.5) * halfWidth
                let at = point(u, across, h * 0.82 + 0.05)
                let turn = kit.roadTurn(at: (d0 + u * length) / lap)
                let size = SIMD3<Float>(Float(rng.double(8...20)), 0.12, Float(rng.double(1...2.2)))
                batch.add("glint", m.glint) { g in
                    g.sphere(radius: 1, segments: 10, rings: 4, place: RaceGeometry.Place(at: at, turn: turn, scale: size))
                }
            }
        }
        extras(kind, tones: t, batch: &batch, rng: &rng, count: max(6, Int(length / 9))) { u, across in
            let uu = 0.08 + 0.84 * u
            let w = across < 0 ? width(uu, -1) : width(uu, 1)
            return (point(uu, across * w * 0.8, h * 0.8), kit.roadTurn(at: (d0 + uu * length) / lap))
        }
        let entity = batch.entity(name: "spill")
        return entity
    }

    // MARK: A round pool

    /// A round pool `radius` across in its own frame (its foot at y = 0, flat on whatever it lies on), with the
    /// same rim, middle, lobes and glints as a road spill. For puddles a hazard leaves and splats a scene drops.
    static func pool(radius: Float, kind: Kind, colour: HexColor? = nil, seed: Int) -> Entity {
        let t = tones(kind, colour: colour)
        let m = materials(kind, t)
        var rng = TrackRandom(seed: UInt64(bitPattern: Int64(seed) &* 0x2545_F491 &+ 0x77))
        let phases = (0..<3).map { _ in Float(rng.unit()) * 2 * .pi }
        let h = rimHeight(kind)
        let n = 36
        func r(_ a: Float) -> Float {
            radius * (0.86 + 0.1 * sin(3 * a + phases[0]) + 0.06 * sin(5 * a + phases[1]) + 0.03 * sin(9 * a + phases[2]))
        }
        // Rings from the outside in: (share of the outline's radius, height, extra outward).
        let rings: [(Float, Float, Float)] = [(1, 0, 0.8), (0.97, h * 0.85, 0), (0.88, h, 0), (0.5, h * 0.72, 0),
                                              (0, h * 0.8, 0)]
        let bands = [0, 0, 1, 2]
        var batch = RaceBatch()
        let keys = ["rim", "body", "middle"]
        let mats = [m.rim, m.body, m.middle]
        func at(_ ring: Int, _ k: Int) -> SIMD3<Float> {
            let a = Float(k % n) / Float(n) * 2 * .pi
            let (share, y, out) = rings[ring]
            let d = r(a) * share + out
            return [cos(a) * d, y, sin(a) * d]
        }
        for ring in 0..<(rings.count - 1) {
            for k in 0..<n {
                let a = at(ring, k), b = at(ring, k + 1), c = at(ring + 1, k + 1), d = at(ring + 1, k)
                var normal = simd_cross(c - a, b - a)
                if normal.y < 0 { normal = -normal }
                let length = simd_length(normal)
                normal = length > 1e-6 ? normal / length : [0, 1, 0]
                batch.add(keys[bands[ring]], mats[bands[ring]]) { g in g.quad(a, b, c, d, normal: normal) }
            }
        }
        for k in 0..<7 {
            let a = Float(k) / 7 * 2 * .pi + Float(rng.unit()) * 0.6
            let lr = radius * Float(rng.double(0.1...0.2))
            let p = SIMD3<Float>(cos(a), 0, sin(a)) * (r(a) + lr * 0.2)
            batch.add("rim", m.rim) { g in
                g.sphere(radius: 1, segments: 10, rings: 5,
                         place: RaceGeometry.Place(at: p, scale: [lr * 1.3, h * 0.95, lr]))
            }
            if k % 2 == 0 {
                let dr = radius * Float(rng.double(0.04...0.08))
                let q = SIMD3<Float>(cos(a + 0.3), 0, sin(a + 0.3)) * (r(a) + lr * 2.2 + dr)
                batch.add("body", m.body) { g in
                    g.sphere(radius: 1, segments: 8, rings: 4, place: RaceGeometry.Place(at: q, scale: [dr, h * 0.7, dr]))
                }
            }
        }
        if kind != .mud {
            for k in 0..<2 {
                let a = Float(k) * 2.4 + phases[0]
                let p = SIMD3<Float>(cos(a), 0, sin(a)) * radius * 0.35 + [0, h * 0.82 + 0.05, 0]
                batch.add("glint", m.glint) { g in
                    g.sphere(radius: 1, segments: 10, rings: 4,
                             place: RaceGeometry.Place(at: p, turn: simd_quatf(angle: a, axis: [0, 1, 0]),
                                                       scale: [radius * 0.28, 0.12, radius * 0.06]))
                }
            }
        }
        extras(kind, tones: t, batch: &batch, rng: &rng, count: max(4, Int(radius / 6))) { u, across in
            let a = Float(u) * 2 * .pi
            let d = r(a) * Float(abs(across)) * 0.75
            return (SIMD3<Float>(cos(a) * d, h * 0.8, sin(a) * d), simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        return batch.entity(name: "pool")
    }

    // MARK: Each kind's own touch

    /// Adds `count` of a kind's small details on its top, placed by `spot(u, across)` (u 0 to 1 along or round
    /// it, across -1 to 1 from its middle to its edge), which returns where and which way.
    private static func extras(_ kind: Kind, tones t: Tones, batch: inout RaceBatch, rng: inout TrackRandom,
                               count: Int, spot: (Double, Double) -> (SIMD3<Float>, simd_quatf)) {
        switch kind {
        case .gravy:
            // Beads of fat floating on it.
            let fat = KitchenMaterial.glazedFood(KitchenPalette.butter.mixed(with: t.body, amount: 0.35))
            for _ in 0..<count {
                let (p, _) = spot(rng.unit(), rng.double(-1...1))
                let s = Float(rng.double(1.2...3))
                batch.add("fat", fat) { g in
                    g.sphere(radius: 1, segments: 8, rings: 4, place: RaceGeometry.Place(at: p, scale: [s, 0.3, s]))
                }
            }
        case .sauce, .chocolate:
            // A few darker specks (seeds and spice) in it.
            let speck = KitchenMaterial.matteFood(t.rim.mixed(with: KitchenPalette.rubber, amount: 0.3))
            for _ in 0..<count {
                let (p, turn) = spot(rng.unit(), rng.double(-1...1))
                batch.add("speck", speck) { g in
                    g.sphere(radius: 1, segments: 6, rings: 3, place: RaceGeometry.Place(at: p, turn: turn,
                                                                                         scale: [1.4, 0.3, 0.8]))
                }
            }
        case .mud:
            // Two kart ruts through it, and clods thrown up round the edge.
            let rut = KitchenMaterial.matteFood(t.middle.mixed(with: KitchenPalette.rubber, amount: 0.35))
            for side in [-0.32, 0.32] {
                for k in 0..<max(4, count / 2) {
                    let u = (Double(k) + 0.5) / Double(max(4, count / 2))
                    let (p, turn) = spot(u, side)
                    batch.add("rut", rut) { g in
                        g.box([12, 0.25, 3], corner: 0.1, segments: 1,
                              place: RaceGeometry.Place(at: p + [0, 0.05, 0], turn: turn))
                    }
                }
            }
            let clod = KitchenMaterial.matteFood(t.rim)
            for _ in 0..<count {
                let (p, turn) = spot(rng.unit(), rng.unit() < 0.5 ? -1.15 : 1.15)
                let s = Float(rng.double(1.5...3.5))
                batch.add("rim", clod) { g in
                    g.box([s, s * 0.7, s * 0.8], corner: s * 0.3, segments: 1, place: RaceGeometry.Place(at: p, turn: turn))
                }
            }
        case .iceCream:
            // Sprinkles, and soft lumps of what hasn't melted yet.
            let colours = [KitchenPalette.chalk, KitchenPalette.butter, KitchenPalette.glazes[1], KitchenPalette.glazes[3]]
            for k in 0..<count {
                let (p, turn) = spot(rng.unit(), rng.double(-1...1))
                let c = colours[k % colours.count].mixed(with: KitchenPalette.ceramic, amount: 0.2)
                let spin = turn * simd_quatf(angle: Float(rng.unit()) * 6.28, axis: [0, 1, 0])
                batch.add("sprinkle\(k % colours.count)", KitchenMaterial.glazedFood(c)) { g in
                    g.box([3, 0.8, 0.9], corner: 0.4, segments: 1, place: RaceGeometry.Place(at: p + [0, 0.3, 0], turn: spin))
                }
            }
            let lump = KitchenMaterial.glazedFood(t.middle)
            for _ in 0..<max(2, count / 6) {
                let (p, _) = spot(rng.unit(), rng.double(-0.8...0.8))
                let s = Float(rng.double(5...10))
                batch.add("middle", lump) { g in
                    g.sphere(radius: 1, segments: 12, rings: 7, place: RaceGeometry.Place(at: p, scale: [s, s * 0.55, s]))
                }
            }
        case .lemonade:
            // Fizz: little bubbles on top.
            let fizz = KitchenMaterial.glazedFood(KitchenPalette.chalk)
            for _ in 0..<count * 2 {
                let (p, _) = spot(rng.unit(), rng.double(-1...1))
                let s = Float(rng.double(0.5...1.2))
                batch.add("fizz", fizz) { g in
                    g.sphere(radius: s, segments: 6, rings: 4, place: RaceGeometry.Place(at: p + [0, 0.2, 0]))
                }
            }
        case .butter:
            break
        case .milk:
            // Ripples: thin rings lying on it, each a bright crest, where drips landed; a few drops round it.
            let crest = KitchenMaterial.glazedFood(KitchenPalette.chalk)
            for k in 0..<max(2, count / 5) {
                let (p, _) = spot(rng.unit(), rng.double(-0.5...0.5))
                let rings = 2 + k % 2
                for r in 0..<rings {
                    let radius = Float(4 + Double(r) * rng.double(4.5...6.5))
                    batch.add("crest", crest) { g in
                        g.torus(major: radius, minor: 0.35, segments: 24, sides: 4,
                                place: RaceGeometry.Place(at: p + [0, 0.15, 0],
                                                          turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]),
                                                          scale: [1, 1, 0.5]))
                    }
                }
            }
            let drop = KitchenMaterial.glazedFood(t.body)
            for _ in 0..<count {
                let (p, _) = spot(rng.unit(), rng.unit() < 0.5 ? -1.3 : 1.3)
                let s = Float(rng.double(1.2...2.8))
                batch.add("drop", drop) { g in
                    g.sphere(radius: 1, segments: 8, rings: 4,
                             place: RaceGeometry.Place(at: p + [0, -0.2, 0], scale: [s, s * 0.5, s]))
                }
            }
        case .water:
            // Beads of water round the patch.
            let bead = KitchenMaterial.glazedFood(t.middle)
            for _ in 0..<count {
                let (p, _) = spot(rng.unit(), rng.unit() < 0.5 ? -1.35 : 1.35)
                let s = Float(rng.double(1.2...3))
                batch.add("bead", bead) { g in
                    g.sphere(radius: 1, segments: 8, rings: 4,
                             place: RaceGeometry.Place(at: p + [0, -0.2, 0], scale: [s, s * 0.55, s]))
                }
            }
        }
    }

    // MARK: Splashes

    /// What a kart's wheels throw up on a surface, or nil for none (the colour of the droplets, and whether they
    /// are wet: wet ones flatten into a splat where they land, dry ones bounce and settle).
    static func splash(for surface: RaceScene.Surface, theme: RaceTheme) -> (colour: HexColor, wet: Bool)? {
        switch surface.look {
        case .gravy: return (surface.grip < 1 ? tones(.mud).body : tones(.gravy).body, true)
        case .suds: return (KitchenPalette.chalk, true)
        case .iceCream: return (tones(.iceCream).middle, true)
        case .milk: return (RaceSurfacePatterns.base(.milk), true)
        // Snow and frost throw up a dry white puff; cereal kicks up crumbs.
        case .snow, .frost: return (KitchenPalette.chalk, false)
        case .cereal: return (RaceSurfacePatterns.base(.cereal), false)
        // Flour kicks up a dry puff (`puff(for:)` makes it a trail of soft clouds); dough pulls up sticky strands;
        // sprinkles scatter; icing flicks up glossy drops; a rack's wires throw up nothing.
        case .flour: return (KitchenPalette.chalk, false)
        case .dough: return (BakeSaleSurfaces.base(.dough), true)
        case .sprinkles: return (BakeSaleSurfaces.sprinkleColours[1], false)
        case .icing: return (BakeSaleSurfaces.base(.icing).mixed(with: KitchenPalette.chalk, amount: 0.3), true)
        case .rack: return nil
        case .grass: return (KitchenPalette.leaf.mixed(with: KitchenPalette.felt, amount: 0.3), false)
        case .steel where surface.grip < 1: return (tones(.water).middle, true)
        case .cloth where surface.speed < 1: return (tones(.lemonade).body, true)
        default:
            // Anything else that drags or slides throws up a little of itself.
            guard surface.speed < 1 || surface.grip < 1 else { return nil }
            return (RaceSceneKit.colour(surface.look, theme: theme), true)
        }
    }
}
#endif
