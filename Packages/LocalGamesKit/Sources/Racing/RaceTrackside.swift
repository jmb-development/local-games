#if os(iOS)
import SwiftUI
import RealityKit
import AppUI
import RealtimeKit

/// The things right beside the toy track that give it scale and speed (laid out by `RaceTrackShape`): crumbs and
/// peas on the cloth between the slab and the rail, rows of spice jars standing along straights like a wall, mugs
/// and plates stacked on the inside of the tightest bends, and a giant whisk whose wires arch over the road.
///
/// Scale: about 6 units per centimetre, so a spice jar is 41 tall (7 cm, about two karts high), a stack of three
/// mugs 142 (three 9.5 cm mugs at 5 units per cm), a crumb 2.5 to 5.5 across. Everything is merged per material
/// (the crumbs per eighth of the lap, so the far ones are culled) and casts no shadows. Built once per circuit.
@MainActor
enum RaceTrackside {
    // MARK: Verge

    /// The crumbs and peas, merged: one entity per material per eighth of the lap.
    static func verge(_ bits: [RaceTrackShape.VergeBit], course: RaceCourse) -> Entity {
        let root = Entity()
        root.name = "verge"
        guard !bits.isEmpty else { return root }
        let crust = KitchenMaterial.matteFood(KitchenPalette.crust)
        let cookie = KitchenMaterial.matteFood(KitchenPalette.cookie.mixed(with: KitchenPalette.crust, amount: 0.3))
        let pea = KitchenMaterial.glazedFood(KitchenPalette.leaf)
        for chunk in 0..<RaceTrackShape.vergeChunks {
            var batch = RaceBatch()
            for bit in bits where bit.chunk == chunk {
                let hill = Float(course.roadHeight(atDistance: bit.distance))
                let size = Float(bit.size)
                let turn = simd_quatf(angle: Float(bit.turn), axis: [0, 1, 0])
                switch bit.kind {
                case .pea:
                    batch.add("pea", pea) {
                        $0.sphere(radius: size, segments: 8, rings: 6,
                                  place: RaceGeometry.Place(at: Race3DScene.world(bit.position, y: hill + size * 0.92)))
                    }
                case .crust, .cookie:
                    let h = size * 0.5
                    let place = RaceGeometry.Place(at: Race3DScene.world(bit.position, y: hill + h / 2 - 0.1), turn: turn)
                    batch.add(bit.kind == .crust ? "crust" : "cookie", bit.kind == .crust ? crust : cookie) {
                        $0.box([size, h, size * 0.75], corner: min(0.7, h * 0.45), segments: 1, place: place)
                    }
                }
            }
            if !batch.isEmpty { root.addChild(batch.entity(name: "verge-\(chunk)")) }
        }
        return root
    }

    // MARK: Spice rows and stacks

    /// Spice rows (merged: a handful of draw calls for every jar on the lap) and the stacks on bends, each on a
    /// soft contact shadow.
    static func props(_ spots: [RaceTrackShape.Trackside], course: RaceCourse) -> Entity {
        let root = Entity()
        root.name = "trackside"
        guard !spots.isEmpty else { return root }
        let glazes = [0, 1, 3].map { KitchenPalette.glazes[$0].mixed(with: KitchenPalette.ceramic, amount: 0.4) }
        let jarBody: [SIMD2<Float>] = [[0, 0], [8.4, 0], [9, 0.6], [9, 30], [8.2, 33], [6.5, 34], [0, 34]]
        var batch = RaceBatch()
        var jarIndex = 0
        for spot in spots where spot.kind == .spiceRow {
            let forward = Vec2(angle: spot.heading)
            let half = Double(spot.count - 1) * RaceTrackShape.jarSpacing / 2
            let hill = Float(course.roadHeight(atDistance: spot.distance))
            for k in 0..<spot.count {
                let p = spot.position + forward * (Double(k) * RaceTrackShape.jarSpacing - half)
                let base = Race3DScene.world(p, y: hill)
                let glaze = jarIndex % glazes.count
                batch.add("jar\(glaze)", KitchenMaterial.ceramic(tint: glazes[glaze])) {
                    $0.lathe(jarBody, segments: 18, place: RaceGeometry.Place(at: base))
                }
                batch.add("label", KitchenMaterial.ceramic(tint: KitchenPalette.cabinetCream)) {
                    $0.cylinder(radius: 9.12, height: 13, segments: 18, caps: false,
                                place: RaceGeometry.Place(at: base + [0, 16, 0]))
                }
                let wood = jarIndex % 3 != 1
                batch.add(wood ? "lidWood" : "lidSteel",
                          wood ? KitchenMaterial.wood(.dark) : KitchenMaterial.steelBrushed) {
                    $0.cylinder(radius: 7.2, height: 7, segments: 18, place: RaceGeometry.Place(at: base + [0, 37.5, 0]))
                }
                batch.add("jarShadow", KitchenMaterial.contactShadow()) {
                    $0.quad(base + [-13, 0.2, -13], base + [13, 0.2, -13], base + [13, 0.2, 13], base + [-13, 0.2, 13],
                            normal: [0, 1, 0])
                }
                jarIndex += 1
            }
        }
        batch.add(to: root)

        // Stacks: the kit's mugs and plates at counter-top scale.
        for spot in spots where spot.kind != .spiceRow {
            let holder = Entity()
            holder.addChild(KitchenProps.contactShadow(radius: Float(RaceTrackShape.stackRadius) * 1.4))
            if spot.kind == .mugStack {
                holder.addChild(KitchenProps.mugStack(unit: 5, count: 3))
            } else {
                holder.addChild(KitchenProps.plateStack(unit: 4.4, count: 6))
            }
            holder.position = Race3DScene.world(spot.position, y: Float(course.roadHeight(atDistance: spot.distance)))
            holder.orientation = simd_quatf(angle: Float(spot.distance.truncatingRemainder(dividingBy: 6.28)), axis: [0, 1, 0])
            root.addChild(holder)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: The whisk arch

    /// A giant balloon whisk lying across the road with its wires arching over it (scene units, in the bridge's
    /// frame: +x along the road, +z across): five wire loops fanned along the road meeting at both feet outside
    /// the rails, a steel collar and a wooden handle lying on the cloth beyond one foot.
    static func whiskArch(halfSpan r: Float) -> Entity {
        var b = RaceBatch()
        b.add("steel", KitchenMaterial.steel) { g in
            for tilt in [-26, -13, 0, 13, 26] as [Float] {
                let a = tilt * .pi / 180
                let up = SIMD3<Float>(-sin(a), cos(a), 0)
                let loop: [SIMD3<Float>] = (0...28).map { j in
                    let t = Float(j) / 28 * .pi
                    return up * (r * sin(t)) + SIMD3<Float>(0, 0, r * cos(t))
                }
                g.tube(loop, radius: 2.0, sides: 8, reference: [1, 0, 0])
            }
            // The collar where the wires meet the handle, and a cap at the far foot.
            g.cylinder(radius: 11, height: 16, segments: 20,
                       place: RaceGeometry.Place(at: [0, 10, r + 6], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
            g.sphere(radius: 6, segments: 12, rings: 8, place: RaceGeometry.Place(at: [0, 3, -r]))
        }
        b.add("handle", KitchenMaterial.wood(.light)) { g in
            g.cylinder(radius: 9.5, height: 110, segments: 18,
                       place: RaceGeometry.Place(at: [0, 9.5, r + 14 + 55], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        let whisk = b.entity(name: "whiskArch")
        return whisk
    }

    // MARK: Steam

    /// A plume of soft puffs rising from a kettle's spout and fading (only where the tier draws see-through
    /// surfaces). Moved by `Race3DScene` while the camera is near.
    struct Steam {
        let root: Entity
        let puffs: [Entity]
        /// The spout's tip in world space.
        let origin: SIMD3<Float>
    }

    static let puffCount = 4

    static func steam(at origin: SIMD3<Float>, mesh: MeshResource, material: any RealityKit.Material) -> Steam {
        let root = Entity()
        root.name = "steam"
        root.position = origin
        let puffs = (0..<puffCount).map { _ -> Entity in
            let puff = ModelEntity(mesh: mesh, materials: [material])
            puff.components.set(OpacityComponent(opacity: 0))
            root.addChild(puff)
            return puff
        }
        KitchenProps.castsShadows(root, false)
        return Steam(root: root, puffs: puffs, origin: origin)
    }

    /// Moves a plume on to `time` (seconds): each puff rises 70, swells and fades on a 2.4 s loop, staggered.
    static func animate(_ steam: Steam, time: Double) {
        for (k, puff) in steam.puffs.enumerated() {
            let phase = Float((time / 2.4 + Double(k) / Double(steam.puffs.count)).truncatingRemainder(dividingBy: 1))
            let s = 0.6 + phase * 1.6
            puff.position = [phase * 8, phase * 70, sin(phase * 5 + Float(k)) * 3]
            puff.scale = [s, s, s]
            puff.components.set(OpacityComponent(opacity: 0.55 * sin(phase * .pi)))
        }
    }
}
#endif
