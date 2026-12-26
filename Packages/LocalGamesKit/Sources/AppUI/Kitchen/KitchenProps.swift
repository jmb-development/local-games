#if os(iOS)
import GameCore
import RealityKit
import SwiftUI
import UIKit

/// Reusable kitchen props built from primitives and lathe meshes (docs/ART_DIRECTION.md 8e). Every builder takes
/// `unit` = the size of 1 cm in your scene (Spoon Ball about 0.01, Racing / Kickabout about 1; pass a bigger unit
/// for giant set dressing) and returns a fresh `Entity`. Each prop is built once per (unit, tint) and then cloned,
/// so instancing is cheap and meshes and materials are shared.
///
/// Conventions: props stand on y = 0 (their foot touches the table), centred on the origin; long cutlery lies along
/// +X with its business end at +X; figures face +X. Static props cast no shadows (figures and dice do); call
/// `KitchenProps.castsShadows(_:_:)` to change that. One hero colour per prop at most.
///
///     let mug = KitchenProps.mug(unit: 1, tint: KitchenPalette.glazes[1])
///     mug.position = [120, 0, -80]
///     root.addChild(mug)
@MainActor
public enum KitchenProps {
    /// Cloths for `tableTop`.
    public enum Cloth: Hashable, Sendable {
        /// Plain linen.
        case linen
        /// Gingham with this check colour (`KitchenPalette.ginghamBlue` / `.ginghamRed`).
        case gingham(HexColor)
        /// A bare wooden table.
        case wood
    }

    private static var prototypes: [String: Entity] = [:]
    /// The contact shadows' planes by radius: a figure dressed again mid-match gets the one already made (a mesh is never
    /// changed once built; each shadow is its own entity, scaled and faded by itself).
    private static var contactPlanes: [Float: MeshResource] = [:]

    // MARK: Mesh builders

    /// The shared lathe builder (see `KitchenMeshes.lathe`). Profile points are (radius, height) in scene units.
    public static func lathe(profile: [SIMD2<Float>], segments: Int = 24) -> MeshResource? {
        KitchenMeshes.lathe(profile: profile, segments: segments)
    }

    // MARK: Crockery

    /// A dinner plate, 26 cm across, with a foot ring and a raised rim.
    public static func plate(unit: Float, tint: HexColor = KitchenPalette.ceramic) -> Entity {
        prototype("plate", unit, tint) {
            let profile: [SIMD2<Float>] = [[0, 0.4], [7.5, 0.4], [8, 0], [8.6, 0], [9, 0.5], [12.4, 1.6], [13, 2.2],
                                           [12.6, 2.3], [9.2, 1.0], [8.5, 0.8], [0, 0.8]]
            return model(lathe(profile: cm(profile, unit), segments: 36), KitchenMaterial.ceramic(tint: tint))
        }
    }

    /// A mug, 8.4 cm across and 9.5 cm tall, handle toward +X. `coffee` fills it near the top.
    public static func mug(unit: Float, tint: HexColor = KitchenPalette.ceramic, coffee: Bool = false) -> Entity {
        prototype("mug-\(coffee)", unit, tint) {
            let root = Entity()
            let glaze = KitchenMaterial.ceramic(tint: tint)
            let profile: [SIMD2<Float>] = [[0, 0], [3.6, 0], [4.0, 0.4], [4.2, 1.2], [4.2, 9.2], [4.0, 9.5], [3.75, 9.5],
                                           [3.75, 9.5], [3.75, 0.9], [0, 0.9]]
            root.addChild(model(lathe(profile: cm(profile, unit)), glaze, name: "body"))
            let handle = model(KitchenMeshes.torus(major: 2.4 * unit, minor: 0.55 * unit, sweep: 200 * .pi / 180), glaze,
                               name: "handle")
            handle.position = [4.4 * unit, 4.9 * unit, 0]
            root.addChild(handle)
            if coffee {
                let surface = model(.generateCylinder(height: 0.1 * unit, radius: 3.74 * unit),
                                    KitchenMaterial.glazedFood(KitchenPalette.chocolate), name: "coffee")
                surface.position = [0, 7.8 * unit, 0]
                root.addChild(surface)
            }
            return root
        }
    }

    /// A bowl, 15 cm across and 7 cm deep.
    public static func bowl(unit: Float, tint: HexColor = KitchenPalette.ceramic) -> Entity {
        prototype("bowl", unit, tint) {
            let profile: [SIMD2<Float>] = [[0, 0], [3.5, 0], [3.8, 0.6], [4.4, 0.8], [6.5, 2.5], [7.4, 5], [7.5, 7],
                                           [7.1, 7], [6.9, 5.2], [6.0, 2.8], [3.5, 1.2], [0, 1.1]]
            return model(lathe(profile: cm(profile, unit), segments: 32), KitchenMaterial.ceramic(tint: tint))
        }
    }

    /// A teacup on its saucer (saucer 15 cm across), handle toward +X.
    public static func teacup(unit: Float, tint: HexColor = KitchenPalette.ceramic) -> Entity {
        prototype("teacup", unit, tint) {
            let root = Entity()
            let glaze = KitchenMaterial.ceramic(tint: tint)
            let saucer: [SIMD2<Float>] = [[0, 0.3], [4.5, 0.3], [5, 0], [5.6, 0], [7.2, 1.0], [7.5, 1.3], [7.2, 1.4],
                                          [5.4, 0.9], [0, 0.9]]
            root.addChild(model(lathe(profile: cm(saucer, unit), segments: 32), glaze, name: "saucer"))
            let cup: [SIMD2<Float>] = [[0, 0.9], [2.2, 0.9], [2.4, 1.3], [4.2, 4.5], [4.6, 6.8], [4.3, 6.8],
                                       [4.3, 6.8], [3.9, 4.6], [2.2, 1.6], [0, 1.6]]
            root.addChild(model(lathe(profile: cm(cup, unit), segments: 28), glaze, name: "cup"))
            let handle = model(KitchenMeshes.torus(major: 1.6 * unit, minor: 0.4 * unit, sweep: 210 * .pi / 180), glaze,
                               name: "handle")
            handle.position = [4.6 * unit, 4.6 * unit, 0]
            root.addChild(handle)
            return root
        }
    }

    /// A salt shaker, 9 cm tall: cream ceramic body, steel cap.
    public static func saltShaker(unit: Float, tint: HexColor = KitchenPalette.chalk) -> Entity {
        prototype("salt", unit, tint) {
            let root = Entity()
            let body: [SIMD2<Float>] = [[0, 0], [1.9, 0], [2.0, 0.3], [2.0, 6.8], [1.8, 7.2], [0, 7.2]]
            root.addChild(model(lathe(profile: cm(body, unit)), KitchenMaterial.ceramic(tint: tint), name: "body"))
            let cap: [SIMD2<Float>] = [[1.85, 6.9], [1.95, 7.0], [1.95, 8.2], [1.6, 8.9], [0.8, 9.1], [0, 9.15]]
            root.addChild(model(lathe(profile: cm(cap, unit)), KitchenMaterial.steel, name: "cap"))
            return root
        }
    }

    // MARK: Cutlery (lying flat, along +X)

    /// A fork, 19 cm, tines toward +X.
    public static func fork(unit: Float) -> Entity {
        prototype("fork", unit, .white) {
            let root = Entity()
            let steel = KitchenMaterial.steel
            root.addChild(box([10, 0.35, 1.6], at: [-4, 0.18, 0], unit, steel, corner: 0.17))
            root.addChild(box([3, 0.3, 0.9], at: [2.4, 0.15, 0], unit, steel, corner: 0.14))
            root.addChild(box([2.6, 0.3, 2.4], at: [4.8, 0.15, 0], unit, steel, corner: 0.14))
            for z in [-0.9, -0.3, 0.3, 0.9] as [Float] {
                root.addChild(box([3.6, 0.25, 0.36], at: [7.6, 0.13, z], unit, steel, corner: 0.12))
            }
            return root
        }
    }

    /// A table knife, 22 cm, blade toward +X.
    public static func knife(unit: Float) -> Entity {
        prototype("knife", unit, .white) {
            let root = Entity()
            root.addChild(box([9.5, 0.8, 1.6], at: [-6, 0.4, 0], unit, KitchenMaterial.steelBrushed, corner: 0.38))
            root.addChild(box([12, 0.2, 2.0], at: [4.6, 0.1, 0], unit, KitchenMaterial.steel, corner: 0.09))
            return root
        }
    }

    /// A metal spoon, 18 cm, bowl toward +X.
    public static func spoon(unit: Float) -> Entity {
        prototype("spoon", unit, .white) {
            let root = Entity()
            let steel = KitchenMaterial.steel
            root.addChild(box([10, 0.3, 1.2], at: [-3.5, 0.15, 0], unit, steel, corner: 0.14))
            let bowl = model(.generateSphere(radius: unit), steel, name: "bowl")
            bowl.scale = [2.6, 0.5, 1.9]
            bowl.position = [4.8 * unit, 0.5 * unit, 0]
            root.addChild(bowl)
            return root
        }
    }

    /// A wooden spoon, 30 cm, bowl toward +X.
    public static func woodenSpoon(unit: Float, tone: KitchenMaterial.WoodTone = .light) -> Entity {
        prototype("woodenSpoon-\(tone)", unit, .white) {
            let root = Entity()
            let wood = KitchenMaterial.wood(tone)
            let handle = model(.generateCylinder(height: 20 * unit, radius: 0.6 * unit), wood, name: "handle")
            handle.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            handle.position = [-5 * unit, 0.6 * unit, 0]
            root.addChild(handle)
            let bowl = model(.generateSphere(radius: unit), wood, name: "bowl")
            bowl.scale = [3.6, 0.9, 2.6]
            bowl.position = [8.5 * unit, 0.9 * unit, 0]
            root.addChild(bowl)
            return root
        }
    }

    // MARK: Wood

    /// A chopping board, 40 x 28 x 2 cm, with a handle hole at +X. Grain runs along X.
    public static func choppingBoard(unit: Float, tone: KitchenMaterial.WoodTone = .light) -> Entity {
        prototype("board-\(tone)", unit, .white) {
            let root = Entity()
            root.addChild(box([40, 2, 28], at: [0, 1, 0], unit, KitchenMaterial.wood(tone, grain: true), corner: 1))
            let hole = model(.generateCylinder(height: 0.05 * unit, radius: 1.3 * unit),
                             KitchenMaterial.unlit(tone.colour.mixed(with: KitchenPalette.chocolate, amount: 0.5)),
                             name: "hole")
            hole.position = [16.5 * unit, 2.01 * unit, 0]
            root.addChild(hole)
            return root
        }
    }

    /// A rolling pin, 30 cm barrel along X with two handles.
    public static func rollingPin(unit: Float) -> Entity {
        prototype("rollingPin", unit, .white) {
            let root = Entity()
            let sideways = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            let barrel = model(.generateCylinder(height: 30 * unit, radius: 2.5 * unit), KitchenMaterial.wood(.raw), name: "barrel")
            barrel.orientation = sideways
            barrel.position = [0, 2.5 * unit, 0]
            root.addChild(barrel)
            for side in [-1, 1] as [Float] {
                let handle = model(.generateCylinder(height: 8 * unit, radius: 1.1 * unit), KitchenMaterial.wood(.dark),
                                   name: "handle")
                handle.orientation = sideways
                handle.position = [side * 19 * unit, 2.5 * unit, 0]
                root.addChild(handle)
            }
            return root
        }
    }

    // MARK: Metal

    /// A frying pan, 23 cm across, cast-iron dark with a wooden handle toward +X.
    public static func fryingPan(unit: Float) -> Entity {
        prototype("pan", unit, .white) {
            let root = Entity()
            let iron = KitchenMaterial.matteFood(KitchenPalette.castIron)
            let profile: [SIMD2<Float>] = [[0, 0], [9, 0], [11, 3.5], [11.4, 3.7], [10.9, 3.8], [8.8, 0.5], [0, 0.5]]
            root.addChild(model(lathe(profile: cm(profile, unit), segments: 32), iron, name: "pan"))
            let handle = box([16, 1.6, 2.4], at: [19.5, 3.4, 0], unit, KitchenMaterial.wood(.dark), corner: 0.7)
            handle.orientation = simd_quatf(angle: 0.12, axis: [0, 0, 1])
            root.addChild(handle)
            return root
        }
    }

    // MARK: Food

    /// A cherry tomato, 2.6 cm across, with a leafy calyx and stem.
    public static func cherryTomato(unit: Float) -> Entity {
        prototype("tomato", unit, .white) {
            let root = Entity()
            let fruit = model(.generateSphere(radius: 1.3 * unit), KitchenMaterial.glazedFood(KitchenPalette.tomato), name: "fruit")
            fruit.scale = [1, 0.9, 1]
            fruit.position = [0, 1.17 * unit, 0]
            root.addChild(fruit)
            let leaf = KitchenMaterial.matteFood(KitchenPalette.leaf)
            for k in 0..<5 {
                let a = Float(k) * 2 * .pi / 5
                let sepal = box([1.0, 0.1, 0.32], at: [cos(a) * 0.45, 2.3, sin(a) * 0.45], unit, leaf, corner: 0.04)
                sepal.orientation = simd_quatf(angle: -a, axis: [0, 1, 0])
                root.addChild(sepal)
            }
            root.addChild(cylinder(radius: 0.12, height: 0.6, at: [0, 2.6, 0], unit, leaf))
            return root
        }
    }

    /// A pea, 0.9 cm across.
    public static func pea(unit: Float) -> Entity {
        prototype("pea", unit, .white) {
            let pea = model(.generateSphere(radius: 0.45 * unit), KitchenMaterial.glazedFood(KitchenPalette.leaf), name: "pea")
            pea.position = [0, 0.45 * unit, 0]
            let root = Entity()
            root.addChild(pea)
            return root
        }
    }

    /// A lemon, 8 cm long along X.
    public static func lemon(unit: Float) -> Entity {
        prototype("lemon", unit, .white) {
            let root = Entity()
            let body = model(.generateSphere(radius: 3 * unit), KitchenMaterial.glazedFood(KitchenPalette.glazes[0]), name: "lemon")
            body.scale = [1.35, 1, 1]
            body.position = [0, 3 * unit, 0]
            root.addChild(body)
            return root
        }
    }

    /// A cookie with chocolate chips, 7 cm across.
    public static func cookie(unit: Float) -> Entity {
        prototype("cookie", unit, .white) {
            let root = Entity()
            root.addChild(cylinder(radius: 3.5, height: 0.9, at: [0, 0.45, 0], unit, KitchenMaterial.matteFood(KitchenPalette.cookie)))
            let chip = KitchenMaterial.matteFood(KitchenPalette.chocolate)
            let spots: [SIMD2<Float>] = [[1.4, 0.6], [-1.2, 1.5], [-0.4, -1.8], [1.8, -1.4], [-2.2, -0.4], [0.3, 0.2]]
            for s in spots {
                root.addChild(box([0.7, 0.35, 0.6], at: [s.x, 0.95, s.y], unit, chip, corner: 0.15))
            }
            return root
        }
    }

    /// A bread loaf, 25 cm long along X: a crusty base and a domed top.
    public static func breadLoaf(unit: Float) -> Entity {
        prototype("loaf", unit, .white) {
            let root = Entity()
            let crust = KitchenMaterial.matteFood(KitchenPalette.crust)
            root.addChild(box([24, 6, 11], at: [0, 3, 0], unit, crust, corner: 2.5))
            let top = model(.generateSphere(radius: unit), crust, name: "top")
            top.scale = [12.2, 4.6, 5.6]
            top.position = [0, 5.4 * unit, 0]
            root.addChild(top)
            return root
        }
    }

    /// A head of broccoli, 12 cm tall.
    public static func broccoli(unit: Float) -> Entity {
        prototype("broccoli", unit, .white) {
            let root = Entity()
            let stalkColour = KitchenPalette.leaf.mixed(with: KitchenPalette.chalk, amount: 0.3)
            root.addChild(cylinder(radius: 1.4, height: 6.5, at: [0, 3.25, 0], unit, KitchenMaterial.matteFood(stalkColour)))
            let floret = KitchenMaterial.matteFood(KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.35))
            let tops: [SIMD3<Float>] = [[0, 9.4, 0], [2.4, 8.2, 0.6], [-2.2, 8.3, 1.0], [0.6, 8.1, -2.4],
                                        [-0.9, 8.0, 2.4], [1.6, 8.6, 2.0], [-1.8, 8.4, -1.8]]
            for (k, p) in tops.enumerated() {
                let f = model(.generateSphere(radius: (k == 0 ? 2.9 : 2.4) * unit), floret, name: "floret")
                f.position = p * unit
                root.addChild(f)
            }
            return root
        }
    }

    // MARK: Table, cloth and backdrop

    /// The table: a square `span` (scene units) of cloth at y = 0 with its outer 35% fading into
    /// `KitchenPalette.wall`, so it melts into `skyDome` with no hard edge. `cell` is one gingham check in cm.
    /// The cloth receives shadows but casts none.
    public static func tableTop(span: Float, cloth: Cloth = .gingham(KitchenPalette.ginghamCheck), unit: Float,
                                cell: Float = 4) -> Entity {
        let root = Entity()
        root.name = "tableTop"
        let material: any RealityKit.Material
        switch cloth {
        case .linen: material = KitchenMaterial.linen(repeats: max(1, span / (12 * unit)))
        case .gingham(let check): material = KitchenMaterial.gingham(check: check, repeats: max(1, span / (2 * cell * unit)))
        case .wood: material = KitchenMaterial.wood(.light, grain: true, grainRepeats: max(1, span / (60 * unit)))
        }
        let top = model(.generatePlane(width: span, depth: span), material, name: "cloth")
        root.addChild(top)
        if let fade = KitchenTextures.horizonFade() {
            let veil = model(.generatePlane(width: span, depth: span),
                             KitchenMaterial.unlitTexture(fade, key: "horizon"), name: "horizonFade")
            veil.position = [0, 0.05 * unit, 0]
            root.addChild(veil)
        }
        castsShadows(root, false)
        return root
    }

    /// The backdrop: an unlit dome of `radius` shading from `KitchenPalette.wall` at the horizon to `wallZenith`
    /// overhead (and `wall` below). Pair it with `.background(KitchenPalette.wall.color)` on the RealityView so
    /// letterboxing never flashes.
    public static func skyDome(radius: Float, bands: Int = 8) -> Entity {
        let root = Entity()
        root.name = "skyDome"
        let n = max(2, bands)
        // Below the horizon: one wall-coloured band.
        root.addChild(domeBand(radius: radius, from: -.pi / 2, to: 0, colour: KitchenPalette.wall))
        for b in 0..<n {
            let from = Float(b) / Float(n) * .pi / 2, to = Float(b + 1) / Float(n) * .pi / 2
            let colour = KitchenPalette.wall.mixed(with: KitchenPalette.wallZenith, amount: (Double(b) + 0.5) / Double(n))
            root.addChild(domeBand(radius: radius, from: from, to: to, colour: colour))
        }
        castsShadows(root, false)
        return root
    }

    // MARK: Play pieces

    /// A peg figurine about 4.3 cm tall (2.5 heads), facing +X: a deep base disc (1.4 x body width) with an enamel
    /// mark pin, a capsule body in toy paint, an optional cream `band` (the required team cue), a head in `skin`
    /// and two rubber dot eyes; no mouth. Children are named "base", "body" (lean / wobble this), "head", "band",
    /// "markPin". Scale with `unit`.
    ///
    ///     let f = KitchenProps.figure(paint: TeamColor.kickabout[1].bright, deep: TeamColor.kickabout[1].deep,
    ///                                 markIndex: nil, band: true, unit: 10)
    public static func figure(paint: HexColor, deep: HexColor, markIndex: Int? = nil, band: Bool = false,
                              skin: HexColor = KitchenPalette.skin, unit: Float) -> Entity {
        prototype("figure-\(paint.rgb)-\(deep.rgb)-\(markIndex ?? -1)-\(band)-\(skin.rgb)", unit, .white, castsShadow: true) {
            let root = Entity()
            let bodyRadius: Float = 1.0
            let base = cylinder(radius: bodyRadius * 1.4, height: 0.4, at: [0, 0.2, 0], unit, KitchenMaterial.toyPaintDeep(deep))
            base.name = "base"
            root.addChild(base)
            if let markIndex {
                let pin = cylinder(radius: 0.32, height: 0.12, at: [1.0, 0.44, 0], unit, KitchenMaterial.enamel(tint: KitchenPalette.chalk))
                pin.name = "markPin"
                if let decal = markDecal(index: markIndex, size: 0.5 * unit, colour: PlayerTint(buttonIndex: markIndex).hex) {
                    decal.position = [0, 0.065 * unit, 0]
                    pin.addChild(decal)
                }
                root.addChild(pin)
            }
            let body = Entity()
            body.name = "body"
            root.addChild(body)
            let paintMaterial = KitchenMaterial.toyPaint(paint)
            body.addChild(cylinder(radius: bodyRadius, height: 1.6, at: [0, 1.2, 0], unit, paintMaterial))
            let shoulders = model(.generateSphere(radius: bodyRadius * unit), paintMaterial, name: "shoulders")
            shoulders.position = [0, 2.0 * unit, 0]
            body.addChild(shoulders)
            if band {
                let b = cylinder(radius: bodyRadius * 1.04, height: 0.45, at: [0, 1.45, 0], unit,
                                 KitchenMaterial.toyPaint(KitchenPalette.ceramic))
                b.name = "band"
                body.addChild(b)
            }
            let head = model(.generateSphere(radius: 0.85 * unit), KitchenMaterial.toyPaint(skin), name: "head")
            head.position = [0, 3.45 * unit, 0]
            body.addChild(head)
            let eye = KitchenMaterial.unlit(KitchenPalette.rubber)
            for z in [-0.3, 0.3] as [Float] {
                let e = model(.generateSphere(radius: 0.11 * unit), eye, name: "eye")
                e.position = [0.8 * unit, 3.6 * unit, z * unit]
                body.addChild(e)
            }
            return root
        }
    }

    /// `figure` in a player's palette colours, with their shape mark on the pin.
    public static func figure(player index: Int, band: Bool = false, skin: HexColor = KitchenPalette.skin,
                              unit: Float) -> Entity {
        figure(paint: PlayerTint(index: index).hex, deep: PlayerTint(buttonIndex: index).hex, markIndex: index,
               band: band, skin: skin, unit: unit)
    }

    /// A 1.6 cm die in chalk enamel with rubber pips, `face` (1...6) up. Opposite faces sum to 7.
    public static func die(face: Int = 1, unit: Float) -> Entity {
        prototype("die-\(min(max(face, 1), 6))", unit, .white, castsShadow: true) {
            let root = Entity()
            let cube = Entity()
            cube.name = "cube"
            let s: Float = 1.6
            cube.addChild(box([s, s, s], at: [0, 0, 0], unit, KitchenMaterial.enamel(tint: KitchenPalette.chalk), corner: 0.28))
            let pip = KitchenMaterial.unlit(KitchenPalette.rubber)
            let pipMesh = MeshResource.generateCylinder(height: 0.02 * unit, radius: 0.15 * unit)
            // Face value -> outward normal on the unrotated cube.
            let faces: [(Int, SIMD3<Float>)] = [(1, [0, 1, 0]), (6, [0, -1, 0]), (2, [1, 0, 0]), (5, [-1, 0, 0]),
                                                 (3, [0, 0, 1]), (4, [0, 0, -1])]
            for (value, n) in faces {
                for p in pipLayout(value) {
                    let e = ModelEntity(mesh: pipMesh, materials: [pip])
                    let h = s / 2 + 0.005
                    let d: Float = 0.4
                    if n.y != 0 {
                        e.position = SIMD3<Float>(p.x * d, n.y * h, p.y * d) * unit
                    } else if n.x != 0 {
                        e.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
                        e.position = SIMD3<Float>(n.x * h, p.x * d, p.y * d) * unit
                    } else {
                        e.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
                        e.position = SIMD3<Float>(p.x * d, p.y * d, n.z * h) * unit
                    }
                    cube.addChild(e)
                }
            }
            let up = faces.first { $0.0 == min(max(face, 1), 6) }?.1 ?? [0, 1, 0]
            // simd_quatf(from:to:) is undefined for opposite vectors, so turn the 6 up explicitly.
            cube.orientation = up.y < -0.5 ? simd_quatf(angle: .pi, axis: [1, 0, 0]) : simd_quatf(from: up, to: [0, 1, 0])
            cube.position = [0, s / 2 * unit, 0]
            root.addChild(cube)
            return root
        }
    }

    /// A player's shape mark as an unlit ground decal in their bright colour (replaces plain rings), `radius`
    /// in scene units, lying on y = 0 facing up, top of the shape toward -Z. Casts no shadow.
    public static func playerMarker(index: Int, radius: Float) -> Entity {
        let root = Entity()
        root.name = "playerMarker"
        if let decal = markDecal(index: index, size: radius * 2, colour: PlayerTint(index: index).hex) {
            root.addChild(decal)
        }
        return root
    }

    /// A soft contact shadow of `radius` (scene units) lying just above y = 0: a round, warm-brown, see-through
    /// pool that fades out well inside its rim (never a hard dark disc). `opacity` nil uses the graphics tier's
    /// strength (stronger on low phones, which have no cast shadows). Put one under every moving hero and call
    /// `settleContactShadow(_:height:unit:)` as the hero leaves the table. Make `radius` about 1.3-1.5 x the
    /// hero's footprint radius: the visible pool is smaller than the plane.
    public static func contactShadow(radius: Float, opacity: Float? = nil) -> Entity {
        let plane = contactPlanes[radius] ?? MeshResource.generatePlane(width: radius * 2, depth: radius * 2)
        contactPlanes[radius] = plane
        let e = model(plane, KitchenMaterial.contactShadow(strength: opacity), name: "contactShadow")
        e.position.y = radius * 0.01
        castsShadows(e, false)
        return e
    }

    /// Shrinks and fades a contact shadow for a hero `height` scene units above the table (scale
    /// `contactShadowScale`, opacity its square), keeping its x / z scale ratio as 1. Cheap; call it per frame.
    ///
    ///     KitchenProps.settleContactShadow(ballShadow, height: ballY, unit: 1)
    public static func settleContactShadow(_ shadow: Entity, height: Float, unit: Float) {
        let s = contactShadowScale(height: height, unit: unit)
        shadow.scale = [s, 1, s]
        shadow.components.set(OpacityComponent(opacity: s * s))
    }

    /// Contact-shadow scale for a hero `height` scene units above the table: 1 / (1 + height_cm x 0.02).
    public static func contactShadowScale(height: Float, unit: Float) -> Float {
        1 / (1 + max(height, 0) / max(unit, 1e-6) * 0.02)
    }

    /// A billboard name badge: a cream `Surface.card` card with a hairline, the avatar on a disc of the player's
    /// colour, their name and shape mark. `height` in scene units. Nil if rendering fails.
    public static func nameBadge(for player: PlayerInfo, height: Float) -> ModelEntity? {
        AvatarPictures.draw(player.displayLook)
        let content = HStack(spacing: 10) {
            PlayerAvatarView(player: player, size: 64)
            Text(player.name)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(DesignTokens.Ink.primary.light.color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            PlayerMarkBadge(colorIndex: player.colorIndex, size: 26)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(DesignTokens.Surface.card.light.color, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(DesignTokens.Line.hairline.light.color, lineWidth: 2) }
        .frame(width: 300, height: 100)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage, let texture = KitchenTextures.texture(image) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let badge = ModelEntity(mesh: .generatePlane(width: height * 3, height: height), materials: [material])
        badge.name = "nameBadge"
        badge.facesCamera()
        badge.components.set(DynamicLightShadowComponent(castsShadow: false))
        return badge
    }

    // MARK: Utilities

    /// Turns shadow casting on or off for `entity` and all its descendants (decals named "mark" never cast).
    public static func castsShadows(_ entity: Entity, _ casts: Bool) {
        entity.components.set(DynamicLightShadowComponent(castsShadow: casts && entity.name != "mark"))
        for child in entity.children { castsShadows(child, casts) }
    }

    /// Adds an inverted-hull outline (rubber, front faces culled) to every model in `entity`. For figures, karts,
    /// the ball and goal mugs only; off by default; keep under about 120 extra entities per scene.
    public static func addOutline(to entity: Entity, scale: Float = 1.035) {
        var models: [ModelEntity] = []
        func collect(_ e: Entity) {
            if let m = e as? ModelEntity, m.name != "outline" { models.append(m) }
            for c in e.children { collect(c) }
        }
        collect(entity)
        for m in models {
            guard let mesh = m.model?.mesh else { continue }
            let hull = ModelEntity(mesh: mesh, materials: [KitchenMaterial.outline])
            hull.name = "outline"
            hull.scale = [scale, scale, scale]
            hull.components.set(DynamicLightShadowComponent(castsShadow: false))
            m.addChild(hull)
        }
    }

    /// A model entity with one material (an empty entity if the mesh failed).
    public static func model(_ mesh: MeshResource?, _ material: any RealityKit.Material, name: String = "") -> ModelEntity {
        let e = mesh.map { ModelEntity(mesh: $0, materials: [material]) } ?? ModelEntity()
        e.name = name
        return e
    }

    // MARK: Private

    /// Builds a prop once per (name, unit, tint, material quality, graphics tier) and hands out clones.
    static func prototype(_ name: String, _ unit: Float, _ tint: HexColor, castsShadow: Bool = false,
                          build: () -> Entity) -> Entity {
        let key = "\(name)-\(unit)-\(tint.rgb)-\(KitchenMaterial.quality.rawValue)-\(GraphicsSettings.tier.rawValue)"
        if let proto = prototypes[key] { return proto.clone(recursive: true) }
        let proto = build()
        proto.name = proto.name.isEmpty ? name : proto.name
        castsShadows(proto, castsShadow)
        prototypes[key] = proto
        return proto.clone(recursive: true)
    }

    static func cm(_ profile: [SIMD2<Float>], _ unit: Float) -> [SIMD2<Float>] { profile.map { $0 * unit } }

    static func box(_ size: SIMD3<Float>, at position: SIMD3<Float>, _ unit: Float, _ material: any RealityKit.Material,
                            corner: Float = 0) -> ModelEntity {
        let s = size * unit
        let e = model(.generateBox(width: s.x, height: s.y, depth: s.z, cornerRadius: corner * unit), material)
        e.position = position * unit
        return e
    }

    static func cylinder(radius: Float, height: Float, at position: SIMD3<Float>, _ unit: Float,
                                 _ material: any RealityKit.Material) -> ModelEntity {
        let e = model(.generateCylinder(height: height * unit, radius: radius * unit), material)
        e.position = position * unit
        return e
    }

    /// Pip positions (in -1...1 face coordinates) for a die face.
    private static func pipLayout(_ value: Int) -> [SIMD2<Float>] {
        let c: [SIMD2<Float>] = [[-1, -1], [1, 1]]
        let o: [SIMD2<Float>] = [[-1, 1], [1, -1]]
        switch value {
        case 1: return [[0, 0]]
        case 2: return c
        case 3: return c + [[0, 0]]
        case 4: return c + o
        case 5: return c + o + [[0, 0]]
        default: return c + o + [[-1, 0], [1, 0]]
        }
    }

    /// A flat mark decal (`size` across) in `colour`, lying on y = 0 facing up, shape top toward -Z.
    private static func markDecal(index: Int, size: Float, colour: HexColor) -> ModelEntity? {
        let symbol = PlayerTint.markSymbol(forIndex: index)
        guard let texture = KitchenTextures.markDecal(symbol: symbol) else { return nil }
        let e = model(.generatePlane(width: size, height: size),
                      KitchenMaterial.unlitTexture(texture, tint: colour, key: symbol), name: "mark")
        e.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        e.components.set(DynamicLightShadowComponent(castsShadow: false))
        return e
    }

    private static var domeMaterials: [UInt32: any RealityKit.Material] = [:]

    /// One latitude band of the sky dome, seen from inside (profile runs downward so front faces point in).
    private static func domeBand(radius: Float, from: Float, to: Float, colour: HexColor) -> ModelEntity {
        let steps = 4
        var profile: [SIMD2<Float>] = []
        for k in 0...steps {
            let a = to - (to - from) * Float(k) / Float(steps)
            profile.append(SIMD2<Float>(radius * cos(a), radius * sin(a)))
        }
        let material: any RealityKit.Material
        if let hit = domeMaterials[colour.rgb] {
            material = hit
        } else {
            let m = UnlitMaterial(color: colour.uiColor)
            domeMaterials[colour.rgb] = m
            material = m
        }
        return model(KitchenMeshes.lathe(profile: profile, segments: 32), material, name: "skyBand")
    }
}
#endif
