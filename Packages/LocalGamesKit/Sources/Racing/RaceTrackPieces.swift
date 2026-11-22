#if os(iOS)
import SwiftUI
import RealityKit
import AppUI
import RealtimeKit

/// The toy track itself, built from `RaceTrackShape`'s cross-section: the plastic deck (its surface is
/// `RaceKitchen.ribbon` with the piece texture), the kerb lips with their sloped, banked tops and the slab's
/// outer side faces, a clip on the side at every joint, the guard rails with a post at every joint, the soft
/// contact shadow the slab and the rails cast on the cloth, and the start gantry with its countdown lamps.
///
/// Everything here is static and merged: one mesh per material for the whole lap (kerbs in two alternating
/// colours, clips, rails, posts, shadows), so the whole track is about a dozen draw calls whatever its length.
/// Built once per circuit; casts no shadows (only karts do).
@MainActor
enum RaceTrackPieces {
    /// The centreline and what is worked out from it, shared by every piece.
    struct Frame {
        let points: [Vec2]
        /// Unit vectors to the right of travel at each point.
        let rights: [Vec2]
        /// The road's height at each point (bread loaf hills), nil on a flat circuit.
        let heights: [Float]?
        /// Centreline distance of each point.
        let along: [Double]
        /// Signed berm at each point (`RaceTrackShape.berms`).
        let berms: [Double]
        let halfWidth: Double
        let lap: Double
        let piece: Double

        init(track: Track, course: RaceCourse) {
            let pts = track.centerline.points
            let n = pts.count
            points = pts
            rights = (0..<n).map { i in (pts[(i + 1) % n] - pts[(i - 1 + n) % n]).normalized.perpendicular }
            heights = course.isFlat ? nil : (0..<n).map { i in
                Float(course.roadHeight(atDistance: track.centerline.distanceAlong(atSegmentStart: i)))
            }
            along = (0..<n).map { track.centerline.distanceAlong(atSegmentStart: $0) }
            berms = RaceTrackShape.berms(pts)
            halfWidth = track.halfWidth
            lap = track.length
            piece = RaceScenery.pieceLength(lapLength: track.length)
        }

        var count: Int { points.count }
        func hill(_ i: Int) -> Float { heights?[i] ?? 0 }
        /// Which track piece point `i` starts in.
        func pieceIndex(_ i: Int) -> Int { Int(along[i] / piece) }
    }

    // MARK: Sweeps

    /// Sweeps a cross-section round the closed centreline into `g`: `profile(i)` gives the section at point `i` as
    /// (lateral, height above the cloth) points going left to right across the road, the same count at every
    /// point. Each edge of the section gets its own flat normal (hard edges), only segments `keep` accepts.
    static func sweep(_ g: inout RaceGeometry, _ f: Frame, keep: (Int) -> Bool = { _ in true },
                      profile: (Int) -> [SIMD2<Float>]) {
        let n = f.count
        guard n >= 3 else { return }
        var sections: [[SIMD2<Float>]] = []
        sections.reserveCapacity(n)
        for i in 0..<n { sections.append(profile(i)) }
        for i in 0..<n where keep(i) {
            let j = (i + 1) % n
            let a = sections[i], b = sections[j]
            guard a.count == b.count, a.count >= 2 else { continue }
            for e in 0..<(a.count - 1) {
                let pi0 = point(f, i, a[e]), pi1 = point(f, i, a[e + 1])
                let pj0 = point(f, j, b[e]), pj1 = point(f, j, b[e + 1])
                let ni = normal(f, i, a[e], a[e + 1]), nj = normal(f, j, b[e], b[e + 1])
                g.append([pi0, pi1, pj1, pj0], [ni, ni, nj, nj], [[0, 0], [1, 0], [1, 1], [0, 1]], [0, 1, 2, 0, 2, 3])
            }
        }
    }

    /// A flat strip lying on the cloth (plus `lift`) from lateral `from` to `to` (each side picked by `side`), with
    /// texture v running 0 to 1 across it: for the contact shadows.
    static func shadowStrip(_ g: inout RaceGeometry, _ f: Frame, from: Double, to: Double, lift: Float) {
        let n = f.count
        guard n >= 3 else { return }
        for i in 0..<n {
            let j = (i + 1) % n
            let a0 = point(f, i, [Float(from), lift]), a1 = point(f, i, [Float(to), lift])
            let b0 = point(f, j, [Float(from), lift]), b1 = point(f, j, [Float(to), lift])
            let up = SIMD3<Float>(0, 1, 0)
            g.append([a0, a1, b1, b0], [up, up, up, up], [[0, 0], [0, 1], [1, 1], [1, 0]], [0, 1, 2, 0, 2, 3])
        }
    }

    private static func point(_ f: Frame, _ i: Int, _ s: SIMD2<Float>) -> SIMD3<Float> {
        Race3DScene.world(f.points[i] + f.rights[i] * Double(s.x), y: s.y + f.hill(i))
    }

    /// The outward normal of section edge `a` to `b` at point `i` (sections run left to right).
    private static func normal(_ f: Frame, _ i: Int, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD3<Float> {
        let d = b - a
        var n = SIMD2<Float>(-d.y, d.x)
        let length = simd_length(n)
        n = length > 1e-6 ? n / length : [0, 1]
        let r = f.rights[i]
        return SIMD3<Float>(Float(r.x) * n.x, n.y, Float(r.y) * n.x)
    }

    // MARK: The track

    /// Kerbs, slab sides, joint clips, rails and posts, and their contact shadows, for the whole lap.
    static func build(_ f: Frame, theme: RaceTheme, track: Track, course: RaceCourse) -> Entity {
        let root = Entity()
        root.name = "toyTrack"
        let hw = Float(f.halfWidth)
        let edge = Float(RaceTrackShape.slabEdge(halfWidth: f.halfWidth))
        let deck = Float(RaceTrackShape.deckTop), lip = deck + Float(RaceTrackShape.lipHeight)
        let wall = Float(RaceTrackShape.railInner(halfWidth: f.halfWidth))
        let railT = Float(RaceTrackShape.railThickness), railH = Float(RaceTrackShape.railHeight)

        var batch = RaceBatch()
        // Kerb lips, alternating colour piece by piece (like the edges of toy track sections). Each is a step up
        // from the deck, a sloped top that rises on the outside of bends, and the slab's side down to the cloth.
        let kerbA = KitchenMaterial.toyPaint(RaceLook.softened(theme.kerb, amount: 0.12))
        let kerbB = KitchenMaterial.toyPaint(RaceLook.softened(theme.kerbAlt, amount: 0.12))
        for (key, material, even) in [("kerbA", kerbA, true), ("kerbB", kerbB, false)] {
            batch.add(key, material) { g in
                let keep: (Int) -> Bool = { f.pieceIndex($0).isMultiple(of: 2) == even }
                sweep(&g, f, keep: keep) { i in
                    let top = Float(RaceTrackShape.lipTop(berm: f.berms[i], side: 1))
                    return [[hw, deck], [hw, lip], [edge, top], [edge, 0]]
                }
                sweep(&g, f, keep: keep) { i in
                    let top = Float(RaceTrackShape.lipTop(berm: f.berms[i], side: -1))
                    return [[-edge, 0], [-edge, top], [-hw, lip], [-hw, deck]]
                }
            }
        }

        // A clip on the slab's side at every joint, in a darker plastic, and a post on the rail.
        let clip = KitchenMaterial.toyPaint(RaceKitchen.plastic(theme).mixed(with: KitchenPalette.chocolate, amount: 0.3))
        let pieces = max(1, Int((f.lap / f.piece).rounded()))
        batch.add("clip", clip) { g in
            for k in 0..<pieces {
                let d = Double(k) * f.piece
                let pose = track.pose(atDistance: d)
                let hill = Float(course.roadHeight(atDistance: d))
                let turn = Race3DScene.rotation(heading: pose.heading)
                let right = Vec2(angle: pose.heading).perpendicular
                for side in [-1.0, 1.0] {
                    let p = Race3DScene.world(pose.position + right * (side * (Double(edge) + 0.6)), y: 1.1 + hill)
                    g.box([3.4, 1.8, 1.4], corner: 0.4, segments: 1, place: RaceGeometry.Place(at: p, turn: turn))
                }
            }
        }

        // Guard rails on the cloth: the inner face is the physics' wall, a fully rounded top (so the rail catches
        // the light like a glazed sugar rail, not a flat extruded bar), the outer face; in the theme's barrier
        // colour softened toward cream, with a bead of piped icing along the top.
        let rail = KitchenMaterial.toyPaint(RaceLook.softened(theme.barrier, amount: 0.32))
        let round: [SIMD2<Float>] = [[0, 0], [0, railH - 2.4], [0.3, railH - 1.3], [0.9, railH - 0.5], [1.9, railH - 0.05],
                                     [railT / 2, railH], [railT - 1.9, railH - 0.05], [railT - 0.9, railH - 0.5],
                                     [railT - 0.3, railH - 1.3], [railT, railH - 2.4], [railT, 0]]
        batch.add("rail", rail) { g in
            sweep(&g, f) { _ in round.map { SIMD2<Float>(wall + $0.x, $0.y) } }
            sweep(&g, f) { _ in round.reversed().map { SIMD2<Float>(-wall - $0.x, $0.y) } }
        }
        batch.add("railIcing", KitchenMaterial.matteFood(RaceTrackLook.icing)) { g in
            let bead: [SIMD2<Float>] = (0...6).map { k in
                let a = Float.pi - Float(k) / 6 * .pi
                return SIMD2<Float>(cos(a) * 1.1, railH - 0.2 + sin(a) * 0.9)
            }
            sweep(&g, f) { _ in bead.map { SIMD2<Float>(wall + railT / 2 + $0.x, $0.y) } }
            sweep(&g, f) { _ in bead.reversed().map { SIMD2<Float>(-wall - railT / 2 - $0.x, $0.y) } }
        }
        batch.add("post", KitchenMaterial.enamel(tint: KitchenPalette.chalk)) { g in
            for k in 0..<pieces {
                let d = Double(k) * f.piece
                let pose = track.pose(atDistance: d)
                let hill = Float(course.roadHeight(atDistance: d))
                let turn = Race3DScene.rotation(heading: pose.heading)
                let right = Vec2(angle: pose.heading).perpendicular
                for side in [-1.0, 1.0] {
                    let p = Race3DScene.world(pose.position + right * (side * Double(wall + railT / 2)),
                                              y: (railH + 2.4) / 2 + hill)
                    g.box([4, railH + 2.4, railT + 2], corner: 1, segments: 2, place: RaceGeometry.Place(at: p, turn: turn))
                }
            }
        }

        // The soft shadow the slab and the rails cast on the cloth (the half under the slab is hidden by it).
        if let band = contactBand() {
            let strength = min(0.6, GraphicsSettings.profile.contactShadowOpacity * 2)
            batch.add("contact", KitchenMaterial.unlitTexture(band, opacity: strength, key: "race-contact-band")) { g in
                for side in [-1.0, 1.0] {
                    let e = Double(edge), w = Double(wall) + Double(railT) / 2
                    let slab = side > 0 ? (e - 14, e + 14) : (-e - 14, -e + 14)
                    shadowStrip(&g, f, from: slab.0, to: slab.1, lift: 0.15)
                    let r = side > 0 ? (w - 16, w + 16) : (-w - 16, -w + 16)
                    shadowStrip(&g, f, from: r.0, to: r.1, lift: 0.15)
                }
            }
        }
        batch.add(to: root)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A soft band: warm brown with its alpha peaking across the middle (v = 0.5) and fading to clear at both
    /// edges.
    private static func contactBand() -> TextureResource? {
        KitchenTextures.cached("race-contact-band") { ctx, s in
            let c = KitchenPalette.contact
            let steps = 64
            for k in 0..<steps {
                let v = (CGFloat(k) + 0.5) / CGFloat(steps)
                let x = (v - 0.5) / 0.2
                let a = exp(-x * x)
                ctx.setFillColor(c.uiColor(alpha: a).cgColor)
                ctx.fill(CGRect(x: 0, y: CGFloat(k) / CGFloat(steps) * s, width: s, height: s / CGFloat(steps) + 1))
            }
        }
    }

    // MARK: Start gantry

    /// The start gantry: two posts outside the rails with a thin cream ribbon strung between them, chequered on
    /// the side facing the grid, and three lamps hanging under it that light red one by one through the countdown
    /// and all green at the start. The ribbon's height is `RaceFraming.ribbonBottom`/`ribbonTop`, chosen so the
    /// grid shot shows it under the HUD cards and above the numeral.
    struct Gantry {
        let entity: Entity
        /// Each lamp's dark, red and green faces (one is switched on at a time).
        let lamps: [(off: Entity, red: Entity, green: Entity)]
    }

    static func gantry(track: Track, course: RaceCourse, theme: RaceTheme) -> Gantry {
        let root = Entity()
        root.name = "gantry"
        let pose = track.pose(atDistance: 0)
        let hill = Float(course.roadHeight(atDistance: 0))
        root.position = Race3DScene.world(pose.position, y: hill)
        root.orientation = Race3DScene.rotation(heading: pose.heading)
        let wall = Float(RaceTrackShape.railInner(halfWidth: track.halfWidth))
        let reach = wall + 14
        let ribbonBottom = Float(RaceFraming.ribbonBottom), ribbonTop = Float(RaceFraming.ribbonTop)
        let ribbonMid = (ribbonBottom + ribbonTop) / 2
        let ribbonDepth = Float(RaceFraming.ribbonDepth)
        let postTop = ribbonTop + 2.5
        // The lamp pod hangs just under the ribbon's middle.
        let podY = ribbonBottom - 4.2

        var b = RaceBatch()
        b.add("pillar", KitchenMaterial.toyPaint(RaceLook.softened(theme.barrier, amount: 0.18))) { g in
            for side in [Float(-1), 1] {
                g.box([6, postTop, 6], corner: 2, place: RaceGeometry.Place(at: [0, postTop / 2, side * reach]))
                g.sphere(radius: 4.2, segments: 14, rings: 8,
                         place: RaceGeometry.Place(at: [0, postTop + 2, side * reach]))
            }
        }
        b.add("foot", KitchenMaterial.toyPaintDeep(RaceLook.softened(theme.barrier, amount: 0.05))) { g in
            for side in [Float(-1), 1] {
                g.box([14, 3, 14], corner: 1.2, place: RaceGeometry.Place(at: [0, 1.5, side * reach]))
            }
        }
        // The ribbon itself: a thin cream strip from post to post, its chequered face toward the grid.
        b.add("beam", KitchenMaterial.enamel(tint: KitchenPalette.chalk)) { g in
            g.box([ribbonDepth, ribbonTop - ribbonBottom, 2 * reach], corner: 0.4,
                  place: RaceGeometry.Place(at: [0, ribbonMid, 0]))
        }
        b.add("pod", KitchenMaterial.rubber) { g in
            g.box([4, 8, 25], corner: 1.6, place: RaceGeometry.Place(at: [0, podY, 0]))
        }
        // The chequers on the ribbon's face toward the grid (-x): two rows of small squares inside a cream edge.
        let edge: Float = 0.4
        let square: Float = (ribbonTop - ribbonBottom - 2 * edge) / 2
        let columns = Int((2 * (reach - 6) / square).rounded(.down))
        let start = -Float(columns) * square / 2
        let faceX: Float = -ribbonDepth / 2 - 0.05
        let beamY = ribbonBottom + edge + square
        let unlitDark = KitchenMaterial.unlit(KitchenPalette.rubber), unlitLight = KitchenMaterial.unlit(KitchenPalette.chalk)
        for (key, material, parity) in [("chequerDark", unlitDark, 0), ("chequerLight", unlitLight, 1)] {
            b.add(key, material) { g in
                for row in 0..<2 {
                    for col in 0..<columns where (row + col) % 2 == parity {
                        let z0 = start + Float(col) * square, y0 = beamY - square + Float(row) * square
                        g.quad([faceX, y0, z0], [faceX, y0, z0 + square], [faceX, y0 + square, z0 + square],
                               [faceX, y0 + square, z0], normal: [-1, 0, 0])
                    }
                }
            }
        }
        b.add(to: root)

        // Lamps: discs facing the grid, each in three states.
        let disc = MeshResource.generateCylinder(height: 0.5, radius: 2.6)
        let faceOut = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])   // the disc's axis along x
        let dim = KitchenMaterial.unlit(KitchenPalette.rubber.mixed(with: KitchenPalette.chalk, amount: 0.22))
        let red = KitchenMaterial.unlit(KitchenPalette.tomato)
        let green = KitchenMaterial.unlit(KitchenPalette.leaf)
        var lamps: [(off: Entity, red: Entity, green: Entity)] = []
        for z in [Float(-7.5), 0, 7.5] {
            let faces = [dim, red, green].map { material -> Entity in
                let e = ModelEntity(mesh: disc, materials: [material])
                e.position = [-2.1, podY, z]
                e.orientation = faceOut
                root.addChild(e)
                return e
            }
            faces[1].isEnabled = false
            faces[2].isEnabled = false
            lamps.append((faces[0], faces[1], faces[2]))
        }
        KitchenProps.castsShadows(root, false)
        return Gantry(entity: root, lamps: lamps)
    }
}
#endif
