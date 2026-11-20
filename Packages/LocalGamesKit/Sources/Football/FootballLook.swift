#if os(iOS)
import RealityKit
import UIKit
import AppUI

/// How Table Kickabout's board becomes a Warm Kitchen world (docs/ART_DIRECTION.md): a small glazed-tile court in
/// a dark wooden frame on a butcher-block counter, two wire fry baskets lying on their sides for goals (the frame in
/// the defending team's colour, a steel mesh for the net), and a row of jars, a utensil crock and crockery along a
/// tiled backsplash behind the far touchline, where they can never stand between the camera and the play.
///
/// Every texture and material here is built once and cached; the scene asks for them at set-up only.
@MainActor
enum FootballLook {
    // MARK: Colours

    /// The court's two glazed tile tones (alternating bands across the board, like a mown pitch) and the grout.
    /// A muted sage, so both team colours (mint, mustard) and the chalk lines stay the loudest things on it.
    static let tileLight = HexColor(0x93BC8B)
    static let tileDark = HexColor(0x86B07F)
    static let grout = HexColor(0x6F9768)
    /// The wooden frame round the court.
    static let frame = KitchenPalette.woodDark
    /// The fry basket mesh.
    static let mesh = KitchenPalette.steel
    /// The backsplash: cream tiles with warm grout.
    static let splash = KitchenPalette.ceramic
    static let splashGrout = KitchenPalette.wall.mixed(with: KitchenPalette.woodRaw, amount: 0.55)

    /// World units per court texture repeat: one light and one dark band, each two tiles wide.
    static let courtRepeat: Float = 100
    /// World units per backsplash texture repeat (four rows of brick-laid tiles).
    static let splashRepeat: Float = 80

    private static var cache: [String: any RealityKit.Material] = [:]

    // MARK: Materials

    /// The court: banded glazed tiles with grout lines, semi-gloss. Expects UVs in world units / `courtRepeat`.
    static func court() -> any RealityKit.Material {
        tiled("court", texture: courtTexture(), fallback: tileLight, roughness: 0.55, clearcoat: 0.3)
    }

    /// The backsplash tiles, glossier. Expects UVs in world units / `splashRepeat`.
    static func backsplash() -> any RealityKit.Material {
        tiled("splash", texture: splashTexture(), fallback: splash, roughness: 0.35, clearcoat: 0.6)
    }

    /// The fry basket's mesh: an unlit steel grid with clear holes, seen from both sides. Unlit, so it reads as a crisp
    /// net from any angle; the rim carries the lighting.
    static func net() -> any RealityKit.Material {
        if let hit = cache["net"] { return hit }
        var m = UnlitMaterial()
        if let tex = netTexture() {
            m.color = .init(tint: .white, texture: .init(tex))
            m.blending = .transparent(opacity: .init(floatLiteral: 1))
        } else {
            m.color = .init(tint: mesh.uiColor)
            m.blending = .transparent(opacity: .init(floatLiteral: 0.35))
        }
        m.faceCulling = .none
        cache["net"] = m
        return m
    }

    /// Glazed tiles by the graphics tier: a flat colour on simple materials (low phones), the generated tile
    /// texture with a clearcoat on standard ones, plus the kit's gentle glaze ripple as a normal map on high ones
    /// (the meshes carry tangents: `KitchenMeshes.floorQuad` / `wallQuad`).
    private static func tiled(_ key: String, texture: TextureResource?, fallback: HexColor, roughness: Float,
                              clearcoat: Float) -> any RealityKit.Material {
        let quality = KitchenMaterial.quality
        let full = "\(key)-q\(quality.rawValue)"
        if let hit = cache[full] { return hit }
        let material: any RealityKit.Material
        if quality == .simple || texture == nil {
            material = SimpleMaterial(color: fallback.uiColor, roughness: .float(roughness), isMetallic: false)
        } else {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture!))
            m.roughness = .init(floatLiteral: roughness)
            m.metallic = .init(floatLiteral: 0)
            m.clearcoat = .init(floatLiteral: clearcoat)
            m.clearcoatRoughness = .init(floatLiteral: 0.25)
            if quality == .detailed, let ripple = KitchenTextures.detailNormal(.glaze) {
                m.normal = .init(texture: KitchenTextures.repeating(ripple))
            }
            material = m
        }
        cache[full] = material
        return material
    }

    // MARK: Textures

    /// One repeat of the court: a light band then a dark band (left to right), each 2 x 4 tiles, with a grout
    /// line along two edges of every tile and a faint glaze highlight in one corner.
    private static func courtTexture() -> TextureResource? {
        KitchenTextures.cached("kickabout-court-v2-\(tileLight.rgb)-\(tileDark.rgb)") { ctx, s in
            let tile = s / 4
            for col in 0..<4 {
                for row in 0..<4 {
                    let base = col < 2 ? tileLight : tileDark
                    // A whisper of variation from tile to tile, as real glaze has.
                    let shade = (col * 3 + row * 5) % 4
                    let colour = base.mixed(with: shade == 0 ? KitchenPalette.chalk : grout, amount: shade == 0 ? 0.05 : 0.025 * Double(shade))
                    let rect = CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile)
                    ctx.setFillColor(colour.uiColor.cgColor)
                    ctx.fill(rect)
                    ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.07).cgColor)
                    ctx.fill(CGRect(x: rect.minX + tile * 0.12, y: rect.minY + tile * 0.55, width: tile * 0.3, height: tile * 0.3))
                    // A bevel, so each tile reads as raised from its grout: a lit edge toward the key light (up and
                    // left on the board) and a shaded edge opposite, on every tier.
                    let bevel = tile * 0.045
                    ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.16).cgColor)
                    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: tile, height: bevel))
                    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: bevel, height: tile))
                    ctx.setFillColor(grout.uiColor(alpha: 0.35).cgColor)
                    ctx.fill(CGRect(x: rect.minX, y: rect.maxY - bevel, width: tile, height: bevel))
                    ctx.fill(CGRect(x: rect.maxX - bevel, y: rect.minY, width: bevel, height: tile))
                }
            }
            let line = max(2, s * 0.012)
            ctx.setFillColor(grout.uiColor.cgColor)
            for k in 0..<4 {
                ctx.fill(CGRect(x: CGFloat(k) * tile, y: 0, width: line, height: s))
                ctx.fill(CGRect(x: 0, y: CGFloat(k) * tile, width: s, height: line))
            }
        }
    }

    /// Four rows of brick-laid cream tiles (two per row, alternate rows offset by half a tile).
    private static func splashTexture() -> TextureResource? {
        KitchenTextures.cached("kickabout-splash-\(splash.rgb)") { ctx, s in
            ctx.setFillColor(splash.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            let rowH = s / 4, tileW = s / 2
            let line = max(2, s * 0.014)
            ctx.setFillColor(splashGrout.uiColor.cgColor)
            for row in 0..<4 {
                let y = CGFloat(row) * rowH
                ctx.fill(CGRect(x: 0, y: y, width: s, height: line))
                let offset = row % 2 == 0 ? 0 : tileW / 2
                for k in 0..<3 {
                    ctx.fill(CGRect(x: offset + CGFloat(k) * tileW, y: y, width: line, height: rowH))
                }
            }
            // A soft sheen along the top of each tile.
            ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.35).cgColor)
            for row in 0..<4 {
                ctx.fill(CGRect(x: 0, y: CGFloat(row) * rowH + rowH * 0.62, width: s, height: rowH * 0.12))
            }
        }
    }

    /// The fry basket's wire mesh: square cells (`netCells` each way per texture), clear holes, steel wires. Its
    /// panels map world units / `netRepeat`, so every cell is 4 units square.
    static let netCells = 24
    static let netRepeat: Float = 96
    private static func netTexture() -> TextureResource? {
        if let hit = netTextureCache { return hit }
        let columns = netCells, rows = netCells
        guard let image = KitchenTextures.image(size: 512, draw: { ctx, s in
            ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
            let wire = max(2.5, s * 0.006)
            ctx.setFillColor(mesh.uiColor(alpha: 0.95).cgColor)
            for c in 0..<columns {
                ctx.fill(CGRect(x: CGFloat(c) * s / CGFloat(columns), y: 0, width: wire, height: s))
            }
            for r in 0..<rows {
                ctx.fill(CGRect(x: 0, y: CGFloat(r) * s / CGFloat(rows), width: s, height: wire * 1.4))
            }
        }), let tex = KitchenTextures.texture(image, name: "kickabout-net") else { return nil }
        netTextureCache = tex
        return tex
    }
    private static var netTextureCache: TextureResource?

    // MARK: Meshes

    /// A flat rectangle facing up at height `y`, from `min` to `max` (x, z), with UVs in world units divided by
    /// `uvRepeat` (so a tiled texture lines up with the world, the halfway line on a band edge).
    static func floor(min: SIMD2<Float>, max: SIMD2<Float>, y: Float, uvRepeat: Float) -> MeshResource? {
        let corners: [SIMD3<Float>] = [[min.x, y, min.y], [max.x, y, min.y], [min.x, y, max.y], [max.x, y, max.y]]
        let uvs = corners.map { SIMD2<Float>($0.x / uvRepeat, -$0.z / uvRepeat) }
        var d = MeshDescriptor()
        d.positions = MeshBuffers.Positions(corners)
        d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        // Wound so the front faces up (+Y).
        d.primitives = .triangles([0, 2, 1, 1, 2, 3])
        return try? MeshResource.generate(from: [d])
    }

    /// An upright rectangle facing +Z (toward the camera) centred on x = 0, from `bottom` to `top`, `width` wide,
    /// with UVs in world units / `uvRepeat`.
    static func wall(width: Float, bottom: Float, top: Float, uvRepeat: Float) -> MeshResource? {
        let h = width / 2
        let corners: [SIMD3<Float>] = [[-h, bottom, 0], [h, bottom, 0], [-h, top, 0], [h, top, 0]]
        let uvs = corners.map { SIMD2<Float>($0.x / uvRepeat, $0.y / uvRepeat) }
        var d = MeshDescriptor()
        d.positions = MeshBuffers.Positions(corners)
        d.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 0, 1), count: 4))
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        d.primitives = .triangles([0, 1, 2, 1, 3, 2])
        return try? MeshResource.generate(from: [d])
    }

    // MARK: The goal


    /// A wire fry basket lying on its side for the goal at the +x end, in its holder's frame: a square frame in the
    /// defending team's enamel (two posts and a bar) standing just behind the goal line, wide and low, the wire
    /// mesh box (back, roof, sides) running out along +x, and the long handle reaching up and back from the roof.
    /// Turn the holder half a turn for the -x end. Returns the whole goal and the basket (which billows when a
    /// goal goes in).
    static func fryBasket(team: Int, mouthBehind: Float) -> (goal: Entity, basket: Entity) {
        let style = TeamColor.kickabout[min(max(team, 0), 1)]
        let goal = Entity()
        goal.name = "goalBasket"
        let enamel = KitchenMaterial.enamel(tint: style.bright)
        let post: Float = 3.5
        // The posts stand just outside the mouth and the bar just over it, so the ball's path through matches
        // the rules (`FootballPhysics.inMouth`).
        let half = Float(Football.goalHalfWidth) + post
        let top = Float(Football.goalHeight) + post

        for side in [-1, 1] as [Float] {
            let p = KitchenProps.model(.generateCylinder(height: top + post, radius: post), enamel, name: "post")
            p.position = [mouthBehind, (top + post) / 2, side * half]
            goal.addChild(p)
        }
        let bar = KitchenProps.model(.generateBox(width: 2 * post, height: 2 * post, depth: 2 * half + 2 * post,
                                                  cornerRadius: post), enamel, name: "bar")
        bar.position = [mouthBehind, top, 0]
        goal.addChild(bar)

        // The basket: four mesh panels, origin on the mouth so it billows outward.
        let basket = Entity()
        basket.name = "basket"
        basket.position = [mouthBehind, 0, 0]
        // The back stands `Football.netDepth` behind the goal line.
        let mesh = net(), d = Float(Football.netDepth) - mouthBehind, h = top
        // The back, facing the board (turned so its +Z face looks along -x).
        if let back = wall(width: 2 * half, bottom: 0, top: h, uvRepeat: netRepeat) {
            let e = KitchenProps.model(back, mesh, name: "back")
            e.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
            e.position = [d, 0, 0]
            basket.addChild(e)
        }
        // The sides, each facing in.
        for side in [-1, 1] as [Float] {
            if let wallMesh = wall(width: d, bottom: 0, top: h, uvRepeat: netRepeat) {
                let e = KitchenProps.model(wallMesh, mesh, name: "side")
                if side > 0 { e.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0]) }
                e.position = [d / 2, 0, side * half]
                basket.addChild(e)
            }
        }
        // The roof, and the wire floor the tomato rests on.
        if let roof = floor(min: [0, -half], max: [d, half], y: h, uvRepeat: netRepeat) {
            basket.addChild(KitchenProps.model(roof, mesh, name: "roof"))
        }
        if let base = floor(min: [0, -half], max: [d, half], y: 0.3, uvRepeat: netRepeat) {
            basket.addChild(KitchenProps.model(base, mesh, name: "floor"))
        }
        // Steel rails round the back edge and along the roof, like a real basket's wire frame.
        let rail: Float = 1.4
        for (size, at) in [(SIMD3<Float>(2 * rail, 2 * rail, 2 * half), SIMD3<Float>(d, h, 0)),
                           (SIMD3<Float>(2 * rail, h, 2 * rail), SIMD3<Float>(d, h / 2, half)),
                           (SIMD3<Float>(2 * rail, h, 2 * rail), SIMD3<Float>(d, h / 2, -half)),
                           (SIMD3<Float>(d, 2 * rail, 2 * rail), SIMD3<Float>(d / 2, h, half)),
                           (SIMD3<Float>(d, 2 * rail, 2 * rail), SIMD3<Float>(d / 2, h, -half))] {
            let e = KitchenProps.model(.generateBox(size: size, cornerRadius: rail * 0.9), KitchenMaterial.steel,
                                       name: "rail")
            e.position = at
            basket.addChild(e)
        }
        goal.addChild(basket)

        // The handle: from the middle of the roof's back edge, up and back, ending in a hanging loop.
        let tilt: Float = 0.5
        let length: Float = 78
        let handle = KitchenProps.model(.generateBox(width: length, height: 6, depth: 11, cornerRadius: 3), enamel,
                                        name: "handle")
        handle.orientation = simd_quatf(angle: tilt, axis: [0, 0, 1])
        let root = SIMD3<Float>(mouthBehind + d - 4, h + 2, 0)
        handle.position = root + SIMD3<Float>(cos(tilt), sin(tilt), 0) * (length / 2)
        goal.addChild(handle)
        let loop = KitchenProps.model(KitchenMeshes.torus(major: 5, minor: 1.8, segments: 20, sides: 8),
                                      KitchenMaterial.steel, name: "loop")
        loop.position = root + SIMD3<Float>(cos(tilt), sin(tilt), 0) * (length + 4)
        goal.addChild(loop)

        KitchenProps.castsShadows(goal, false)
        bar.components.set(DynamicLightShadowComponent(castsShadow: true))
        handle.components.set(DynamicLightShadowComponent(castsShadow: true))
        return (goal, basket)
    }

    // MARK: The pieces

    private static var pieces: [String: Entity] = [:]

    /// A team's table piece (`FootballPieces`): a salt shaker for Mint, a pepper mill for Mustard, standing on
    /// y = 0 and facing +X. The returned entity is the whole piece (lean, tip and squash it as one); it casts
    /// shadows. Built once per team, material quality and graphics tier, then cloned, so every piece of a team
    /// shares its meshes and materials.
    ///
    /// Salt: a deep-colour foot, a glazed ceramic body in the team colour, a steel dome cap with a rosette of
    /// holes (standard and high tiers) and a pouring spout over the front. Mill: a deep-colour foot, a painted body
    /// in the team colour with the cream band, a light wooden cap and knob, and a steel crank over the front with a
    /// wooden handle. Both carry a cream chevron painted on the front of the body. No faces.
    static func piece(team: Int) -> Entity {
        let t = min(max(team, 0), 1)
        let key = "piece-\(t)-\(KitchenMaterial.quality.rawValue)-\(GraphicsSettings.tier.rawValue)"
        if let proto = pieces[key] { return proto.clone(recursive: true) }
        let style = TeamColor.kickabout[t]
        let kind = FootballPieces.kind(team: t)
        let root = Entity()
        root.name = kind == .saltShaker ? "saltShaker" : "pepperMill"
        let deep = KitchenMaterial.toyPaintDeep(style.deep)
        let cream = KitchenMaterial.enamel(tint: KitchenPalette.ceramic)
        let steel = KitchenMaterial.steel
        let wood = KitchenMaterial.wood(.light)
        func lathe(_ profile: [SIMD2<Float>], _ material: any RealityKit.Material, _ name: String, segments: Int = 28) {
            root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: segments), material, name: name))
        }

        switch kind {
        case .saltShaker:
            lathe(FootballPieces.saltFoot, deep, "foot")
            lathe(FootballPieces.saltBody, KitchenMaterial.ceramic(tint: style.bright), "body")
            lathe(FootballPieces.saltCap, steel, "cap")
            // The spout: a steel tube on the cap's front shoulder, tilted up and out over the front.
            let spout = FootballPieces.saltSpout
            let tube = KitchenProps.model(.generateCylinder(height: spout.length, radius: spout.radius), steel, name: "spout")
            // A cylinder stands along +Y; turning it by -(pi/2 - tilt) about Z points it along (cos tilt, sin tilt).
            tube.orientation = simd_quatf(angle: -(.pi / 2 - spout.tilt), axis: [0, 0, 1])
            tube.position = [spout.centre.x, spout.centre.y, 0]
            root.addChild(tube)
            if GraphicsSettings.profile.materials > .simple {
                // The holes: one on top and a ring of five, sunk most of the way into the dome so each shows as a
                // small dark spot. One of the five sits dead ahead, so no pair of holes straddles the front (a
                // pair there would read as eyes).
                let holes = FootballPieces.saltHoles
                let mesh = MeshResource.generateSphere(radius: holes.radius)
                let dark = KitchenMaterial.unlit(KitchenPalette.rubber)
                let top = KitchenProps.model(mesh, dark, name: "hole")
                top.position = [0, (FootballPieces.saltCap.last?.y ?? 36) - 0.55, 0]
                root.addChild(top)
                for k in 0..<holes.count {
                    let a = Float(k) / Float(holes.count) * 2 * .pi
                    let hole = KitchenProps.model(mesh, dark, name: "hole")
                    hole.position = [cos(a) * holes.ring, holes.ringHeight - 0.45, sin(a) * holes.ring]
                    root.addChild(hole)
                }
            }
        case .pepperMill:
            lathe(FootballPieces.millFoot, deep, "foot")
            lathe(FootballPieces.millBody, KitchenMaterial.toyPaint(style.bright), "body")
            if style.hasCreamBand {
                lathe(FootballPieces.millBand, KitchenMaterial.toyPaint(KitchenPalette.ceramic), "band")
            }
            lathe(FootballPieces.millCap, wood, "cap")
            // The crank: a steel arm from the knob's neck out over the front, and an upright wooden handle.
            let crank = FootballPieces.millCrank
            let arm = KitchenProps.model(.generateBox(width: crank.reach, height: crank.thickness, depth: crank.width,
                                                      cornerRadius: crank.thickness * 0.4), steel, name: "crank")
            arm.position = [crank.reach / 2, crank.height, 0]
            root.addChild(arm)
            let handle = KitchenProps.model(.generateCylinder(height: crank.handleHeight, radius: crank.handleRadius), wood,
                                            name: "handle")
            handle.position = [crank.reach - crank.handleRadius - 0.3,
                               crank.height + crank.thickness / 2 + crank.handleHeight / 2 - 0.3, 0]
            root.addChild(handle)
        }

        // The chevron: two short cream bars meeting in an upward point on the front of the body, each laid along
        // the curve (turned round the axis to where its middle sits) so it hugs the surface.
        let chevron = FootballPieces.chevron(kind)
        let slope: Float = 0.7   // each bar's angle from the horizontal (40 degrees)
        let bar = MeshResource.generateBox(width: 1.8, height: chevron.thickness, depth: chevron.bar,
                                           cornerRadius: min(0.8, chevron.thickness * 0.35))
        for side in [-1, 1] as [Float] {
            let half = chevron.bar / 2
            let z = side * half * cos(slope)
            let y = chevron.apex - half * sin(slope)
            let around = asin(min(max(z / chevron.surface, -1), 1))
            let r = chevron.surface - 0.25
            let e = KitchenProps.model(bar, cream, name: "chevron")
            e.position = [r * cos(around), y, r * sin(around)]
            // Down and out from the point: about +X by `slope` on the +Z side, then turned round the axis.
            e.orientation = simd_quatf(angle: -around, axis: [0, 1, 0]) * simd_quatf(angle: side * slope, axis: [1, 0, 0])
            root.addChild(e)
        }

        KitchenProps.castsShadows(root, true)
        pieces[key] = root
        return root.clone(recursive: true)
    }

    /// The "this is you" pointer: a small glossy drop, point down, `height` tall, standing on its point at y = 0.
    /// Shared mesh; paint it in the player's colour.
    static func pointerMesh() -> MeshResource? {
        if let hit = pointerCache { return hit }
        let profile: [SIMD2<Float>] = [[0, 0], [1.1, 1.0], [2.9, 3.6], [4.2, 6.2], [4.6, 7.8], [4.2, 9.3], [2.8, 10.4],
                                       [0, 10.9]]
        let mesh = KitchenMeshes.lathe(profile: profile, segments: 20)
        pointerCache = mesh
        return mesh
    }
    private static var pointerCache: MeshResource?

    // MARK: Set dressing

    /// A glass storage jar, `height` tall and `radius` round, filled most of the way with `fill` and topped with
    /// a wooden lid. Where the graphics tier has no see-through materials (low phones) it is a cream glazed
    /// canister with a band of the contents' colour instead, as the kit's own jar does.
    static func jar(height: Float, radius: Float, fill: HexColor, level: Float = 0.7) -> Entity {
        let root = Entity()
        root.name = "jar"
        let profile: [SIMD2<Float>] = [[0, 0], [radius - 2, 0], [radius, 2], [radius, height - 4], [radius - 2, height - 2],
                                       [radius - 3, height]]
        if GraphicsSettings.profile.transparency {
            let contents = KitchenProps.model(.generateCylinder(height: height * level, radius: radius * 0.9),
                                              KitchenMaterial.matteFood(fill), name: "contents")
            contents.position = [0, height * level / 2 + 1, 0]
            root.addChild(contents)
            root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 28), KitchenMaterial.glass,
                                             name: "glass"))
        } else {
            root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 28),
                                             KitchenMaterial.ceramic(tint: KitchenPalette.ceramic), name: "canister"))
            let band = KitchenProps.model(.generateCylinder(height: height * 0.22, radius: radius + 0.4),
                                          KitchenMaterial.matteFood(fill), name: "band")
            band.position = [0, height * 0.45, 0]
            root.addChild(band)
        }
        let lid = KitchenProps.model(.generateCylinder(height: 9, radius: radius - 1), KitchenMaterial.wood(.light, grain: true),
                                     name: "lid")
        lid.position = [0, height + 3.5, 0]
        root.addChild(lid)
        return root
    }

    /// A glazed utensil crock holding two wooden spoons and a steel spoon, standing upright.
    static func utensilCrock(height: Float, radius: Float) -> Entity {
        let root = Entity()
        root.name = "crock"
        let profile: [SIMD2<Float>] = [[0, 0], [radius - 3, 0], [radius, 3], [radius, height - 3], [radius - 1, height],
                                       [radius - 5, height], [radius - 5, 6], [0, 6]]
        root.addChild(KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 32),
                                         KitchenMaterial.ceramic(tint: KitchenPalette.glazes[1].mixed(with: KitchenPalette.ceramic, amount: 0.35)),
                                         name: "pot"))
        // Wooden spoons standing up: the kit spoon lies along +X, so stand it on end (bowl up) and lean it.
        // The kit spoons lie along +X (handle end at -X): stand them on end, bowl up, and lean them apart.
        let up = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        for (k, lean) in [(-1, Float(0.2)), (1, Float(-0.16))] {
            let u: Float = 3
            let spoon = KitchenProps.woodenSpoon(unit: u, tone: k < 0 ? .light : .raw)
            spoon.orientation = simd_quatf(angle: lean, axis: [1, 0, 0]) * simd_quatf(angle: Float(k) * 0.12, axis: [0, 0, 1]) * up
            spoon.position = [Float(k) * radius * 0.3, 8 + 15 * u, 0]
            root.addChild(spoon)
        }
        let u: Float = 3.5
        let ladle = KitchenProps.spoon(unit: u)
        ladle.orientation = simd_quatf(angle: -0.3, axis: [1, 0, 0]) * up
        ladle.position = [radius * 0.05, 8 + 8.5 * u, radius * 0.3]
        root.addChild(ladle)
        return root
    }

    /// A backsplash of cream tiles, `width` wide and `height` tall, standing on the counter (y = 0) facing the
    /// camera.
    static func backsplashWall(width: Float, height: Float) -> Entity {
        let root = Entity()
        root.name = "backsplash"
        root.addChild(KitchenProps.model(wall(width: width, bottom: 0, top: height, uvRepeat: splashRepeat), backsplash(),
                                         name: "tiles"))
        // A wooden upstand where the wall meets the counter.
        let upstand = KitchenProps.model(.generateBox(width: width, height: 8, depth: 4, cornerRadius: 1),
                                         KitchenMaterial.wood(.dark), name: "upstand")
        upstand.position = [0, 4, 2]
        root.addChild(upstand)
        KitchenProps.castsShadows(root, false)
        return root
    }
}
#endif
