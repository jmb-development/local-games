#if os(iOS)
import RealityKit
import UIKit

// Bigger counter-top props (docs/LAUNCH_NOTES.md, Racing polish item 4, and the room backdrop): a cereal box, a
// kettle, stacked mugs, storage jars and canisters, a utensil crock, a potted herb, a stack of plates and a
// toaster. Same conventions as the rest of `KitchenProps`: `unit` = scene units per centimetre, standing on y = 0,
// centred on the origin, built once and cloned, no shadows cast, one hero colour at most.
@MainActor
public extension KitchenProps {
    /// A cereal box 19 cm wide (x), 28 cm tall and 7 cm deep, its printed front facing +Z: a `tint` packet with a
    /// cream panel and a plain round motif (no words, no faces).
    static func cerealBox(unit: Float, tint: HexColor = KitchenPalette.butter) -> Entity {
        prototype("cerealBox", unit, tint) {
            let root = Entity()
            root.addChild(box([19, 28, 7], at: [0, 14, 0], unit, KitchenMaterial.paintedWood(tint: tint), corner: 0.35))
            let label = model(.generatePlane(width: 16 * unit, height: 22 * unit),
                              KitchenMaterial.printed(cerealLabel(tint), fallback: KitchenPalette.cabinetCream,
                                                      key: "cereal-\(tint.rgb)"),
                              name: "label")
            label.position = [0, 14.5 * unit, 3.52 * unit]
            root.addChild(label)
            return root
        }
    }

    /// A stove-top kettle about 19 cm tall in `tint` enamel: a wide body, a wooden knob, a spout toward +X and a
    /// wooden handle arching over the top.
    static func kettle(unit: Float, tint: HexColor = KitchenPalette.glazes[1]) -> Entity {
        prototype("kettle", unit, tint) {
            let root = Entity()
            let enamel = KitchenMaterial.enamel(tint: tint)
            let body: [SIMD2<Float>] = [[0, 0], [8.6, 0], [9.3, 0.5], [9.6, 2.5], [9.2, 8.5], [7.6, 12.6], [5.2, 14.6],
                                        [4.8, 15.0], [4.8, 15.0], [0, 15.2]]
            root.addChild(model(lathe(profile: cm(body, unit), segments: 32), enamel, name: "body"))
            let knob = model(.generateSphere(radius: 1.5 * unit), KitchenMaterial.wood(.dark), name: "knob")
            knob.position = [0, 16.2 * unit, 0]
            knob.scale = [1, 0.8, 1]
            root.addChild(knob)
            // The spout: leaning 40 degrees from upright toward +X, its foot in the body's side.
            let lean: Float = 40 * .pi / 180
            let spout = model(.generateCylinder(height: 9 * unit, radius: 1.05 * unit), enamel, name: "spout")
            spout.orientation = simd_quatf(angle: -lean, axis: [0, 0, 1])
            let foot = SIMD3<Float>(8.0, 6.5, 0)
            let direction = SIMD3<Float>(sin(lean), cos(lean), 0)
            spout.position = (foot + direction * 4.5) * unit
            root.addChild(spout)
            // The handle: a torus arc turned to arch over the top, both ends in the shoulders.
            let handle = model(KitchenMeshes.torus(major: 6.5 * unit, minor: 0.9 * unit, sweep: 140 * .pi / 180),
                               KitchenMaterial.wood(.dark), name: "handle")
            handle.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            handle.position = [0, 12 * unit, 0]
            root.addChild(handle)
            return root
        }
    }

    /// `count` mugs stacked rim on foot (about 9.5 cm each), cycling through `tints`, each turned a little so the
    /// handles do not line up. Built from `mug`, so the meshes are shared.
    static func mugStack(unit: Float, count: Int = 3, tints: [HexColor] = KitchenPalette.glazes) -> Entity {
        let root = Entity()
        root.name = "mugStack"
        let palette = tints.isEmpty ? [KitchenPalette.ceramic] : tints
        for k in 0..<max(1, count) {
            let cup = mug(unit: unit, tint: palette[k % palette.count])
            cup.position = [Float(k % 2) * 0.3 * unit, Float(k) * 9.5 * unit, 0]
            cup.orientation = simd_quatf(angle: Float(k) * 1.9 + 0.4, axis: [0, 1, 0])
            root.addChild(cup)
        }
        return root
    }

    /// A storage jar `height` cm tall and `radius` cm round with a wooden lid, filled to `level` (0...1) with
    /// `fill` (pasta, lentils, flour). Glass where the graphics tier allows transparency; otherwise a cream
    /// ceramic canister with a band of the contents' colour, so it reads the same at a glance.
    static func jar(unit: Float, fill: HexColor, level: Float = 0.7, height: Float = 16, radius: Float = 6) -> Entity {
        let lvl = min(max(level, 0.1), 0.95)
        return prototype("jar-\(lvl)-\(height)-\(radius)", unit, fill) {
            let root = Entity()
            if GraphicsSettings.profile.transparency {
                let contents = cylinder(radius: radius * 0.9, height: height * lvl, at: [0, height * lvl / 2 + 0.4, 0],
                                        unit, KitchenMaterial.matteFood(fill))
                contents.name = "contents"
                root.addChild(contents)
                let wall: [SIMD2<Float>] = [[0, 0], [radius - 0.6, 0], [radius, 0.6], [radius, height - 1.2],
                                            [radius - 0.6, height - 0.5], [radius - 0.9, height]]
                root.addChild(model(lathe(profile: cm(wall, unit), segments: 28), KitchenMaterial.glass, name: "glass"))
            } else {
                let wall: [SIMD2<Float>] = [[0, 0], [radius - 0.5, 0], [radius, 0.5], [radius, height - 0.5],
                                            [radius - 0.5, height], [0, height]]
                root.addChild(model(lathe(profile: cm(wall, unit), segments: 24), KitchenMaterial.ceramic(), name: "canister"))
                let band = cylinder(radius: radius + 0.05, height: height * 0.3, at: [0, height * 0.45, 0], unit,
                                    KitchenMaterial.ceramic(tint: fill.mixed(with: KitchenPalette.ceramic, amount: 0.35)))
                band.name = "band"
                root.addChild(band)
            }
            let lid = cylinder(radius: radius - 0.3, height: 2.4, at: [0, height + 1.0, 0], unit,
                               KitchenMaterial.wood(.light, grain: true))
            lid.name = "lid"
            root.addChild(lid)
            return root
        }
    }

    /// A glazed ceramic canister 14 cm tall in `tint` with a wooden lid and knob.
    static func canister(unit: Float, tint: HexColor = KitchenPalette.ceramic) -> Entity {
        prototype("canister", unit, tint) {
            let root = Entity()
            let body: [SIMD2<Float>] = [[0, 0], [6.0, 0], [6.5, 0.5], [6.5, 12.6], [6.2, 13], [0, 13]]
            root.addChild(model(lathe(profile: cm(body, unit), segments: 28), KitchenMaterial.ceramic(tint: tint), name: "body"))
            root.addChild(cylinder(radius: 6.3, height: 1.4, at: [0, 13.6, 0], unit, KitchenMaterial.wood(.light, grain: true)))
            let knob = model(.generateSphere(radius: 1.1 * unit), KitchenMaterial.wood(.dark), name: "knob")
            knob.position = [0, 14.6 * unit, 0]
            root.addChild(knob)
            return root
        }
    }

    /// A glazed utensil crock 16 cm tall holding two wooden spoons and a steel spoon, standing upright.
    static func utensilCrock(unit: Float, tint: HexColor = KitchenPalette.glazes[1].mixed(with: KitchenPalette.ceramic, amount: 0.35)) -> Entity {
        prototype("crock", unit, tint) {
            let root = Entity()
            let profile: [SIMD2<Float>] = [[0, 0], [6.2, 0], [7, 0.8], [7, 15.2], [6.7, 16], [5.8, 16], [5.8, 1.5], [0, 1.5]]
            root.addChild(model(lathe(profile: cm(profile, unit), segments: 32), KitchenMaterial.ceramic(tint: tint), name: "pot"))
            // The kit's spoons lie along +X (handle toward -X); turned a quarter about Z they stand bowl-up.
            let up = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            let su = 0.85 * unit
            for (k, lean) in [(Float(-1), Float(0.2)), (Float(1), Float(-0.16))] {
                let spoon = woodenSpoon(unit: su, tone: k < 0 ? .light : .raw)
                spoon.orientation = simd_quatf(angle: lean, axis: [1, 0, 0]) * simd_quatf(angle: k * 0.12, axis: [0, 0, 1]) * up
                spoon.position = [k * 2.0 * unit, 1.5 * unit + 15 * su, 0]
                root.addChild(spoon)
            }
            let ladle = spoon(unit: unit)
            ladle.orientation = simd_quatf(angle: -0.3, axis: [1, 0, 0]) * up
            ladle.position = [0.3 * unit, 1.5 * unit + 13.5 * unit, 2.0 * unit]
            root.addChild(ladle)
            return root
        }
    }

    /// A terracotta pot about 11 cm tall with dark soil and a mound of leafy herb (about 20 cm overall).
    static func pottedHerb(unit: Float) -> Entity {
        prototype("herb", unit, .white) {
            let root = Entity()
            let pot: [SIMD2<Float>] = [[0, 0], [4.4, 0], [4.6, 0.3], [5.6, 8.6], [6.3, 8.8], [6.3, 11], [5.5, 11],
                                       [5.5, 10], [0, 10]]
            root.addChild(model(lathe(profile: cm(pot, unit), segments: 28), KitchenMaterial.stoneware(pot: true), name: "pot"))
            let leaf = KitchenMaterial.matteFood(KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.15))
            let clumps: [SIMD4<Float>] = [[0, 15.5, 0, 4.2], [2.8, 13.6, 1.2, 3.2], [-2.6, 13.8, 1.6, 3.3],
                                          [0.8, 13.4, -2.9, 3.1], [-1.6, 17.6, -1.0, 2.6], [1.9, 17.2, 1.4, 2.4]]
            for c in clumps {
                let e = model(.generateSphere(radius: c.w * unit), leaf, name: "leaves")
                e.position = SIMD3<Float>(c.x, c.y, c.z) * unit
                e.scale = [1, 0.85, 1]
                root.addChild(e)
            }
            return root
        }
    }

    /// `count` dinner plates stacked (about 1.3 cm apart), every other one in `accent`.
    static func plateStack(unit: Float, count: Int = 4, tint: HexColor = KitchenPalette.ceramic,
                           accent: HexColor = KitchenPalette.glazes[1]) -> Entity {
        let root = Entity()
        root.name = "plateStack"
        for k in 0..<max(1, count) {
            let p = plate(unit: unit, tint: k % 2 == 1 ? accent : tint)
            p.position = [0, Float(k) * 1.3 * unit, 0]
            p.orientation = simd_quatf(angle: Float(k) * 0.7, axis: [0, 1, 0])
            root.addChild(p)
        }
        return root
    }

    /// A two-slot toaster 28 cm long (x), 18 cm deep and 19 cm tall in brushed steel (or `tint` enamel), with a
    /// lever on the +X end.
    static func toaster(unit: Float, tint: HexColor? = nil) -> Entity {
        prototype("toaster", unit, tint ?? KitchenPalette.steelBrushed) {
            let root = Entity()
            let shell = tint.map { KitchenMaterial.enamel(tint: $0) } ?? KitchenMaterial.steelBrushed
            root.addChild(box([28, 18, 18], at: [0, 9.6, 0], unit, shell, corner: 4))
            let slot = KitchenMaterial.unlit(KitchenPalette.rubber)
            for z in [-3.6, 3.6] as [Float] {
                root.addChild(box([20, 0.2, 2.2], at: [0, 18.62, z], unit, slot, corner: 0.08))
            }
            root.addChild(box([2.2, 1.6, 4], at: [15, 13, 0], unit, KitchenMaterial.rubber, corner: 0.6))
            for x in [-11, 11] as [Float] {
                for z in [-6.5, 6.5] as [Float] {
                    root.addChild(cylinder(radius: 1.1, height: 0.8, at: [x, 0.4, z], unit, KitchenMaterial.rubber))
                }
            }
            return root
        }
    }

    // MARK: Private

    /// The cereal packet's front: a cream panel with a ring of round pieces inside a plain circle, symmetric so
    /// the plane's texture orientation never shows.
    private static func cerealLabel(_ tint: HexColor) -> TextureResource? {
        KitchenTextures.cached("cereal-label-\(tint.rgb)") { ctx, s in
            ctx.setFillColor(tint.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // Two bands top and bottom in a deeper shade.
            let deep = tint.mixed(with: KitchenPalette.syrup, amount: 0.35)
            ctx.setFillColor(deep.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s * 0.1))
            ctx.fill(CGRect(x: 0, y: s * 0.9, width: s, height: s * 0.1))
            // The cream panel.
            let panel = CGRect(x: s * 0.12, y: s * 0.2, width: s * 0.76, height: s * 0.6)
            ctx.setFillColor(KitchenPalette.cabinetCream.uiColor.cgColor)
            ctx.addPath(CGPath(roundedRect: panel, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil))
            ctx.fillPath()
            // A bowl seen from above: a glaze circle with a ring of cereal pieces.
            let c = CGPoint(x: s / 2, y: s / 2), r = s * 0.24
            ctx.setFillColor(KitchenPalette.glazes[1].uiColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setFillColor(KitchenPalette.chalk.uiColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r * 0.8, y: c.y - r * 0.8, width: 1.6 * r, height: 1.6 * r))
            ctx.setStrokeColor(KitchenPalette.crust.uiColor.cgColor)
            ctx.setLineWidth(s * 0.018)
            for k in 0..<10 {
                let a = CGFloat(k) / 10 * 2 * .pi
                let p = CGPoint(x: c.x + cos(a) * r * 0.5, y: c.y + sin(a) * r * 0.5)
                ctx.strokeEllipse(in: CGRect(x: p.x - s * 0.03, y: p.y - s * 0.03, width: s * 0.06, height: s * 0.06))
            }
            ctx.strokeEllipse(in: CGRect(x: c.x - s * 0.03, y: c.y - s * 0.03, width: s * 0.06, height: s * 0.06))
        }
    }
}
#endif
