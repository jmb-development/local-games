#if os(iOS)
import Foundation
import RealityKit
import AppUI
import RealtimeKit

/// The Dinner Cup's 3D art (`RaceSceneArt` subclasses), by each scene's `art` key.
@MainActor
enum DinnerCupArt {
    static let arts: [String: RaceSceneArt.Type] = [
        "dinner.settingUp": SettingUpArt.self,
        "dinner.cooking": CookingArt.self,
        "dinner.table": DinnerTableArt.self,
        "dinner.cleanup": CleanupArt.self,
    ]

    /// Scene units per centimetre for the giant kitchen's things (as the room itself: `RaceScenery.roomUnit`).
    static let unit: Float = 6

    // MARK: Shared Dinner Cup pieces

    /// A giant hand (skin, a shirt cuff and sleeve reaching up and out to the left of the road) holding a side
    /// plate flat by its rim: the plate's underside at the origin, `radius` across.
    static func handWithPlate(radius: Float, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let plate = KitchenProps.plate(unit: radius / 13)
        root.addChild(plate)
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
        let sleeve = KitchenMaterial.toyPaint(HexColor(0x4C78B0))
        let hand = Entity()
        // Fingers over the rim on top, the palm under the plate's edge, the thumb along the rim.
        let rimZ = -radius * 0.92
        for k in 0..<4 {
            let x = (Float(k) - 1.5) * 9
            kit.part(kit.roundBox, skin, size: [7.5, 6, 26], at: [x, 5.5, rimZ + 8], in: hand)
        }
        kit.part(kit.roundBox, skin, size: [40, 14, 34], at: [0, 7, rimZ - 18], in: hand)
        kit.part(kit.roundBox, skin, size: [9, 7, 22], at: [-22, 6, rimZ - 4], in: hand,
                 turn: simd_quatf(angle: 0.5, axis: [0, 1, 0]))
        // Wrist, cuff and sleeve, rising up and away from the road.
        let lean = simd_quatf(angle: -0.55, axis: [1, 0, 0])
        kit.part(kit.cylinder, skin, size: [15, 30, 15], at: [0, 21, rimZ - 40], in: hand, turn: lean)
        kit.part(kit.cylinder, KitchenMaterial.matteFood(HexColor(0xF2EEE6)), size: [19, 12, 19],
                 at: [0, 37, rimZ - 52], in: hand, turn: lean)
        kit.part(kit.cylinder, sleeve, size: [22, 200, 22], at: [0, 127, rimZ - 115], in: hand, turn: lean)
        root.addChild(hand)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Lowers a `handWithPlate` through a hazard's cycle: out of sight while idle, coming down from high above as
    /// it warns (swaying a little, so the shadow under it is the thing to watch), the plate set flat on the road
    /// while it acts, then lifted away.
    static func animateHand(_ e: Entity, phase: RaceSceneCourse.Phase, through: Double, time: Double) {
        let high: Float = 300, ready: Float = 45
        switch phase {
        case .idle:
            Race3DScene.setEnabled(e, false)
            return
        case .warning:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            let eased = t * t * (3 - 2 * t)
            e.position = [Float(sin(time * 2.2)) * 4 * (1 - t), high + (ready - high) * eased, 0]
            e.orientation = simd_quatf(angle: Float(sin(time * 1.7)) * 0.08 * (1 - t), axis: [1, 0, 0])
        case .acting:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            // Down flat for as long as it can catch a kart, then just lifting off at the very end.
            let y: Float = t < 0.15 ? ready * (1 - t / 0.15) : (t > 0.85 ? ready * (t - 0.85) / 0.15 : 0)
            e.position = [0, y, 0]
            e.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        }
    }

    /// Something round rolling across the road (`roller`, its middle `radius` up, inside a child named "spin"):
    /// hidden while idle, nudging out at the side it comes from while it warns, rolling right across (the way its
    /// shove goes) while it acts. With `dropsOff`, the side it rolls toward is an open edge and it drops over it.
    static func animateRoller(_ e: Entity, trap: RaceSceneCourse.Trap, radius: Float, phase: RaceSceneCourse.Phase,
                              through: Double, time: Double, dropsOff drop: Float? = nil) {
        var direction: Float = 1
        if case let .knock(speed) = trap.hazard.effect, speed < 0 { direction = -1 }
        let reach = Float(trap.hazard.halfWidth) + 38
        let start = -direction * reach
        var z = start
        var y = radius
        var roll: Float = 0
        switch phase {
        case .idle:
            Race3DScene.setEnabled(e, false)
            return
        case .warning:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            z = start + direction * 14 * t
            roll = Float(sin(time * 15)) * 0.18 * t
        case .acting:
            Race3DScene.setEnabled(e, true)
            let t = Float(through)
            z = start + direction * 2 * reach * t
            roll = (z - start) / radius
            // Over the open edge (the road's own half width) it drops `drop` to the worktop and rolls on there.
            let past = direction * z - (Float(RaceTracks.halfWidth) + radius * 0.4)
            if let drop, past > 0 {
                y = max(y - past * past / 6, radius - drop)
            }
        }
        e.position = [0, y, z]
        // `roll` already turns the way it travels.
        e.findEntity(named: "spin")?.orientation = simd_quatf(angle: roll, axis: [1, 0, 0])
    }

    /// A tin can lying on its side, its axis along the road, so it rolls across it: steel ends, a coloured
    /// label. Its middle at the origin, the can inside a child named "spin".
    static func can(radius: Float, length: Float, label: HexColor, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let spin = Entity()
        spin.name = "spin"
        // Lying along the road (its axis along x), so it rolls across.
        let lie = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        kit.part(kit.cylinder, KitchenMaterial.steelBrushed, size: [radius, length, radius], at: .zero, in: spin,
                 turn: lie)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(label), size: [radius * 1.03, length * 0.72, radius * 1.03],
                 at: .zero, in: spin, turn: lie)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xF6EFE0)),
                 size: [radius * 1.035, length * 0.16, radius * 1.035], at: .zero, in: spin, turn: lie)
        // A stripe round the label so the roll reads.
        kit.part(kit.box, KitchenMaterial.toyPaint(label.mixed(with: HexColor(0x000000), amount: 0.35)),
                 size: [length * 0.72, radius * 0.25, 2], at: [0, 0, radius * 1.02], in: spin)
        root.addChild(spin)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// An orange (rolling), its middle at the origin, inside a child named "spin".
    static func orange(radius: Float, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let spin = Entity()
        spin.name = "spin"
        kit.part(kit.sphere, KitchenMaterial.glazedFood(HexColor(0xF08A24)), size: [radius, radius, radius],
                 at: .zero, in: spin)
        kit.part(kit.sphere, KitchenMaterial.matteFood(KitchenPalette.leaf), size: [3, 2, 3], at: [0, radius, 0],
                 in: spin)
        root.addChild(spin)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Adds `entity` standing on the worktop beside the road at lap fraction `fraction`, `lateral` across, facing
    /// along the road (turned `turn` more), on a soft contact shadow the size of its footprint.
    @discardableResult
    static func onWorktop(_ entity: Entity, kit: RaceSceneKit, at fraction: Double, lateral: Double,
                          turn: Float = 0) -> Entity {
        var p = kit.roadPoint(at: fraction, lateral: lateral)
        p.y = 0
        RaceSceneDressing.ground(entity)
        entity.position = p
        entity.orientation = kit.roadTurn(at: fraction) * simd_quatf(angle: turn, axis: [0, 1, 0])
        KitchenProps.castsShadows(entity, false)
        kit.root.addChild(entity)
        return entity
    }

    /// A run of slabs following the road from `from` to `to` (lap fractions), `lateral` across and `width` wide,
    /// `height` tall, its bottom `base` above the road's own height there (or above the worktop when `fromWorktop`).
    static func slabRun(from: Double, to: Double, lateral: Double, width: Float, height: Float, base: Float = 0,
                        material: any RealityKit.Material, kit: RaceSceneKit, fromWorktop: Bool = false) {
        let step = 0.008
        let length = Float(step * kit.scene.lapLength) * 1.18
        var f = from
        while f < to - 1e-6 {
            let mid = min(f + step / 2, to)
            var p = kit.roadPoint(at: mid, lateral: lateral)
            let road = p.y
            p.y = (fromWorktop ? 0 : road) + base + height / 2
            let slab = ModelEntity(mesh: kit.box, materials: [material])
            slab.scale = [length, height, width]
            slab.position = p
            slab.orientation = kit.roadTurn(at: mid)
            KitchenProps.castsShadows(slab, false)
            kit.root.addChild(slab)
            f += step
        }
    }
}

// MARK: - 1. Setting Up

/// Setting Up: the shopping has come home. A paper grocery bag the road runs through, a hand setting side plates
/// out on the chopping board and the tea towel, cans rolling out of a tipped bag, and the bag on the home straight
/// that tips over on lap 2 or 3 and spills oranges.
@MainActor
final class SettingUpArt: RaceSceneArt {
    private let paper = HexColor(0xC9A57A)
    /// The bag on the home straight that tips over when the event comes on, and the oranges it spills.
    private var bag: Entity?
    private var spilled: [Entity] = []
    private var tipped: Float = 0
    private var lastTime: Double?

    override func build(in kit: RaceSceneKit) {
        let u = DinnerCupArt.unit
        let bagPaper = KitchenMaterial.matteFood(paper)
        let bagDark = KitchenMaterial.matteFood(paper.mixed(with: HexColor(0x000000), amount: 0.18))

        // The grocery bag the road runs through: tall paper sides just outside the rails, folded tops, and the
        // handles arching over the way in and the way out.
        for side in [-1.0, 1.0] {
            DinnerCupArt.slabRun(from: 0.08, to: 0.2, lateral: side * 150, width: 8, height: 150, material: bagPaper,
                                 kit: kit)
            DinnerCupArt.slabRun(from: 0.08, to: 0.2, lateral: side * 150, width: 11, height: 10, base: 145,
                                 material: bagDark, kit: kit)
        }
        for fraction in [0.081, 0.199] {
            let arch = Entity()
            for side: Float in [-1, 1] {
                kit.part(kit.box, bagDark, size: [6, 70, 6], at: [0, 185, side * 150], in: arch)
            }
            kit.part(kit.box, bagDark, size: [6, 6, 306], at: [0, 220, 0], in: arch)
            KitchenProps.castsShadows(arch, false)
            kit.place(arch, at: fraction, lateral: 0)
        }
        // A baguette and celery leaning on the bag's sides, poking up over its top.
        let baguette = Self.baguette()
        baguette.orientation = simd_quatf(angle: 0.35, axis: [0, 0, 1])
        let bagHolder = Entity()
        bagHolder.addChild(baguette)
        DinnerCupArt.onWorktop(bagHolder, kit: kit, at: 0.12, lateral: 176)
        DinnerCupArt.onWorktop(Self.celery(), kit: kit, at: 0.17, lateral: -172)

        // Beside the start: a cereal box and a loaf.
        DinnerCupArt.onWorktop(KitchenProps.cerealBox(unit: u, tint: KitchenPalette.glazes[0]), kit: kit, at: 0.02,
                               lateral: -240)
        DinnerCupArt.onWorktop(KitchenProps.breadLoaf(unit: u), kit: kit, at: 0.05, lateral: 230, turn: 0.3)
        DinnerCupArt.onWorktop(KitchenProps.canister(unit: u, tint: KitchenPalette.glazes[3]), kit: kit, at: 0.25,
                               lateral: 230)
        DinnerCupArt.onWorktop(KitchenProps.mugStack(unit: u, count: 3), kit: kit, at: 0.27, lateral: -230)

        // The chopping board's far side: the stack of plates the hand is setting out.
        DinnerCupArt.onWorktop(KitchenProps.plateStack(unit: u, count: 6), kit: kit, at: 0.33, lateral: 250)
        DinnerCupArt.onWorktop(KitchenProps.plateStack(unit: u, count: 4, accent: KitchenPalette.glazes[2]), kit: kit,
                               at: 0.37, lateral: 260)

        // Can alley: the bag lying on its side by the road with cans spilling out of it.
        let lying = Entity()
        kit.part(kit.box, bagPaper, size: [210, 100, 180], at: [0, 50, 0], in: lying)
        kit.part(kit.box, KitchenMaterial.matteFood(paper.mixed(with: HexColor(0x000000), amount: 0.45)),
                 size: [200, 90, 4], at: [0, 50, 91], in: lying)
        DinnerCupArt.onWorktop(lying, kit: kit, at: 0.44, lateral: -300)
        let labels = [HexColor(0xD8402E), HexColor(0x3E7CC2), HexColor(0xE6B341)]
        for (k, (f, lateral)) in [(0.427, -172.0), (0.437, -196.0), (0.451, -180.0)].enumerated() {
            let standing = DinnerCupArt.can(radius: 22, length: 50, label: labels[k], kit: kit)
            standing.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            let holder = Entity()
            holder.addChild(standing)
            standing.position = [0, 25, 0]
            DinnerCupArt.onWorktop(holder, kit: kit, at: f, lateral: lateral)
        }
        // The tea towel hangs over the counter's edge on the open left side.
        DinnerCupArt.slabRun(from: 0.5, to: 0.7, lateral: -73, width: 3, height: 17,
                             material: KitchenMaterial.gingham(repeats: 6), kit: kit, fromWorktop: true)

        // The home straight: a milk carton, eggs, a jam jar, and the second bag (which tips over later).
        let milk = Entity()
        kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0xF7F5F0)), size: [56, 120, 56], at: [0, 60, 0], in: milk)
        kit.part(kit.box, KitchenMaterial.toyPaint(HexColor(0x3E7CC2)), size: [57, 30, 57], at: [0, 95, 0], in: milk)
        kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0xF7F5F0)), size: [40, 40, 56], at: [0, 128, 0], in: milk,
                 turn: simd_quatf(angle: .pi / 4, axis: [0, 0, 1]))
        DinnerCupArt.onWorktop(milk, kit: kit, at: 0.86, lateral: 220)
        let eggs = Entity()
        kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0xBFA88A)), size: [180, 36, 66], at: [0, 18, 0], in: eggs)
        for k in 0..<6 {
            kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xF3E6D2)), size: [14, 18, 14],
                     at: [Float(k) * 28 - 70, 42, Float(k % 2) * 8 - 4], in: eggs)
        }
        DinnerCupArt.onWorktop(eggs, kit: kit, at: 0.9, lateral: -230, turn: 0.2)
        DinnerCupArt.onWorktop(Self.jamJar(), kit: kit, at: 0.98, lateral: 215)

        let upright = Entity()
        let body = Entity()
        // Built out from its road-side bottom edge (the body's origin), the hinge it topples over on. That hinge is
        // far enough out (lateral 360) that the fallen bag's mouth ends just outside the rail.
        kit.part(kit.box, bagPaper, size: [180, 210, 100], at: [0, 105, 50], in: body)
        kit.part(kit.box, bagDark, size: [184, 14, 104], at: [0, 206, 50], in: body)
        for k in 0..<3 {
            kit.part(kit.sphere, KitchenMaterial.glazedFood(HexColor(0xF08A24)), size: [22, 22, 22],
                     at: [Float(k) * 40 - 40, 215, 60], in: body)
        }
        upright.addChild(body)
        body.position = [0, 0, -50]
        DinnerCupArt.onWorktop(upright, kit: kit, at: 0.93, lateral: 410)
        bag = body
        // The spilled oranges, out past each end of the fallen bag's mouth, beside the rail.
        for (f, lateral) in [(0.906, 168.0), (0.911, 196.0), (0.949, 172.0), (0.954, 200.0)] {
            let o = DinnerCupArt.orange(radius: 20, kit: kit)
            let holder = Entity()
            holder.addChild(o)
            o.position = [0, 20, 0]
            DinnerCupArt.onWorktop(holder, kit: kit, at: f, lateral: lateral)
            Race3DScene.setEnabled(holder, false)
            spilled.append(holder)
        }
    }

    // MARK: Groceries

    /// A baguette about 260 tall standing on its end: a long loaf turned on a lathe (rounded, tapering ends), with
    /// five paler slashes along its top where it opened in the oven. One draw for the crust, one for the slashes.
    private static func baguette() -> Entity {
        var b = RaceBatch()
        let profile: [SIMD2<Float>] = [[0, 0], [6, 1.5], [11, 7], [14.5, 18], [16, 36], [16.5, 130], [16, 222],
                                       [14.5, 240], [11, 252], [6, 258.5], [0, 260]]
        b.add("crust", KitchenMaterial.matteFood(KitchenPalette.crust)) { $0.lathe(profile, segments: 20) }
        b.add("slash", KitchenMaterial.matteFood(KitchenPalette.cookie.mixed(with: KitchenPalette.butter, amount: 0.35))) { g in
            for k in 0..<5 {
                let y = 48 + Float(k) * 40
                let turn = simd_quatf(angle: 0.5, axis: [1, 0, 0])
                g.sphere(radius: 1, segments: 10, rings: 6,
                         place: RaceGeometry.Place(at: [15.2, y, 0], turn: turn, scale: [3, 17, 6]))
            }
        }
        return b.entity(name: "baguette")
    }

    /// A head of celery: five stalks of mixed heights, splayed a little, each with a fan of leaves at the top.
    private static func celery() -> Entity {
        var b = RaceBatch()
        let stalk = KitchenPalette.leaf.mixed(with: KitchenPalette.chalk, amount: 0.3)
        let leaves = KitchenPalette.leaf.mixed(with: KitchenPalette.felt, amount: 0.3)
        let spots: [(x: Float, z: Float, h: Float, lean: Float)] = [(-10, 0, 190, -0.12), (0, -4, 215, 0),
                                                                    (10, 0, 200, 0.12), (-4, 7, 170, -0.05),
                                                                    (5, 6, 180, 0.07)]
        for spot in spots {
            let turn = simd_quatf(angle: spot.lean, axis: [1, 0, 0]) * simd_quatf(angle: spot.x * 0.01, axis: [0, 0, 1])
            let top = SIMD3<Float>(spot.x, 0, spot.z) + turn.act([0, spot.h, 0])
            b.add("stalk", KitchenMaterial.matteFood(stalk)) { g in
                g.cylinder(radius: 4.2, height: spot.h, segments: 10,
                           place: RaceGeometry.Place(at: [spot.x, spot.h / 2, spot.z], turn: turn, scale: [1, 1, 0.7]))
            }
            b.add("leaves", KitchenMaterial.matteFood(leaves)) { g in
                for k in 0..<4 {
                    let a = Float(k) * 1.6 + spot.x
                    g.sphere(radius: 1, segments: 8, rings: 5,
                             place: RaceGeometry.Place(at: top + [cos(a) * 7, 4 + Float(k % 2) * 6, sin(a) * 7],
                                                       scale: [9, 5, 9]))
                }
            }
        }
        return b.entity(name: "celery")
    }

    /// A jar of jam about 75 tall: a glazed jar with rounded shoulders, a cream label, a butter-yellow lid and a
    /// gingham cover tied over it.
    private static func jamJar() -> Entity {
        var b = RaceBatch()
        let jar: [SIMD2<Float>] = [[0, 0], [26, 0], [29, 2], [30, 6], [30, 50], [28, 57], [22, 61], [21, 64], [0, 64]]
        b.add("jam", KitchenMaterial.glazedFood(KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.3))) {
            $0.lathe(jar, segments: 22)
        }
        b.add("label", KitchenMaterial.matteFood(KitchenPalette.cardStock)) {
            $0.cylinder(radius: 30.4, height: 22, segments: 22, caps: false, place: RaceGeometry.Place(at: [0, 28, 0]))
        }
        b.add("lid", KitchenMaterial.toyPaint(KitchenPalette.butter)) {
            $0.cylinder(radius: 23, height: 7, segments: 22, place: RaceGeometry.Place(at: [0, 67, 0]))
        }
        // The cloth cover: a flattened dome over the lid, its edge hanging down a little (bottom up, like every
        // lathe here, so its faces point out), and the tie round it.
        let cover: [SIMD2<Float>] = [[30, 57], [29, 61], [25, 68], [16, 72], [0, 73]]
        b.add("cover", KitchenMaterial.gingham(check: KitchenPalette.ginghamRed, repeats: 3)) {
            $0.lathe(cover, segments: 22)
        }
        b.add("tie", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            $0.torus(major: 27.8, minor: 1.6, segments: 22, sides: 6,
                     place: RaceGeometry.Place(at: [0, 64, 0], turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        }
        return b.entity(name: "jamJar")
    }

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case DinnerCup.Look.handWithPlate:
            return DinnerCupArt.handWithPlate(radius: Float(trap.hazard.halfWidth) * 1.1, kit: kit)
        case DinnerCup.Look.rollingCan:
            return DinnerCupArt.can(radius: 17, length: Float(trap.hazard.halfLength) * 2.4,
                                    label: HexColor(0xD8402E), kit: kit)
        case DinnerCup.Look.rollingOrange:
            return DinnerCupArt.orange(radius: 20, kit: kit)
        default:
            return nil
        }
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        switch trap.hazard.look {
        case DinnerCup.Look.handWithPlate:
            DinnerCupArt.animateHand(object, phase: phase, through: through, time: time)
        case DinnerCup.Look.rollingCan:
            // Can alley's right side is the counter's open edge: the cans roll off it.
            // Can alley's road is 45 up, open on the right: its cans drop over the edge to the worktop.
            let alley = trap.hazard.at > 0.4 && trap.hazard.at < 0.4755
            DinnerCupArt.animateRoller(object, trap: trap, radius: 17, phase: phase, through: through, time: time,
                                       dropsOff: alley ? 45 + Race3DScene.deckTop : nil)
        case DinnerCup.Look.rollingOrange:
            DinnerCupArt.animateRoller(object, trap: trap, radius: 20, phase: phase, through: through, time: time)
        default:
            return false
        }
        return true
    }

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        guard let bag else { return }
        // The bag wobbles while the event warns, then topples over toward the road and stays down.
        var target: Float = 0
        var wobble: Float = 0
        if let on = events.onStep(0), time > 0 {
            if events.step >= on {
                target = 1
            } else {
                wobble = Float(sin(displayTime * 18)) * 0.06
            }
        }
        // Eases over at the same speed whatever the frame rate (about 0.12 a frame at 60 fps).
        let dt = Float(min(max(displayTime - (lastTime ?? displayTime), 0), 0.1))
        lastTime = displayTime
        tipped += (target - tipped) * (target > tipped ? 1 - pow(0.88, dt * 60) : 1)
        let eased = tipped * tipped
        bag.orientation = simd_quatf(angle: -1.45 * eased + wobble, axis: [1, 0, 0])
        let down = tipped > 0.6
        for o in spilled { Race3DScene.setEnabled(o, down) }
    }
}


// MARK: - 2. Cooking

/// Cooking: carrots being chopped on the board, a row of spice jars round the chicane, the stove with the big
/// frying pan on it (onions frying in the middle, a spatula sweeping round), its handle resting on an upturned
/// mixing bowl, and a wooden spoon down to the counter. When the stove clicks on the burner glows, flames lick up
/// round the pan, the oil spits and steam rises.
@MainActor
final class CookingArt: RaceSceneArt {
    /// The pan's and the bowl's middles: the centres of the scene's two big corners (`DinnerCup.cooking`'s
    /// corners at (400, 1050) and (-1010, 1050), radii 290 and 240).
    static let panCentre = Vec2(110, 760)
    static let bowlCentre = Vec2(-770, 810)
    /// The pan's rim radius, just outside the road's outer rail round the corner (290 + 140).
    static let panRim: Float = 445
    /// The spice jars (by place along the chicane and side) left out because the chicane's other leg passes too
    /// close behind them.
    static let jarGaps: Set<String> = ["0,1", "1,-1", "4,1", "5,1", "6,1", "7,1", "9,-1"]

    private let carrot = HexColor(0xEE7A2A)
    /// What comes on with the stove: the burner's glowing ring, the little flames round the pan's base, the steam.
    private var glow: Entity?
    /// Hot oil shimmering across the pan once the stove is on (the pan drives slippery then).
    private var sizzle: Entity?
    private var tongues: [Entity] = []
    private var steam: [Entity] = []
    private var knobs: [Entity] = []

    override func build(in kit: RaceSceneKit) {
        let u = DinnerCupArt.unit

        // The board: carrots waiting by it and chopped coins scattered on its edges.
        for (f, lateral, turn) in [(0.985, 215.0, 0.3), (0.02, 235.0, -0.2), (0.115, -220.0, 0.5)] {
            DinnerCupArt.onWorktop(carrotEntity(kit: kit), kit: kit, at: f, lateral: lateral, turn: Float(turn))
        }
        let orange = KitchenMaterial.matteFood(carrot)
        for c in 0..<14 {
            let side: Double = c % 2 == 0 ? -1 : 1
            let coin = Entity()
            kit.part(kit.cylinder, orange, size: [9, 2, 9], at: [0, 1, 0], in: coin)
            KitchenProps.castsShadows(coin, false)
            kit.place(coin, at: 0.03 + Double(c) * 0.007, lateral: side * (88 + Double((c * 37) % 40)))
        }

        // The spice jars round the chicane, just outside its rails.
        let fills = [HexColor(0xB8321F), HexColor(0xD9A23A), HexColor(0x6E8B3D), HexColor(0x7A4A26),
                     HexColor(0xE0C27A), HexColor(0x9C2A2A)]
        var n = 0
        var jarAt = 0.17, k = 0
        while jarAt < 0.32 {
            for side in [-1.0, 1.0] where !Self.jarGaps.contains("\(k),\(Int(side))") {
                let jar = KitchenProps.jar(unit: u, fill: fills[n % fills.count], level: 0.55 + Float(n % 3) * 0.12,
                                           height: 14 + Float(n % 2) * 3, radius: 5)
                DinnerCupArt.onWorktop(jar, kit: kit, at: jarAt, lateral: side * 182, turn: Float(n) * 0.7)
                n += 1
            }
            jarAt += 0.016
            k += 1
        }

        // The stove: a dark glass hob under the pan, its knobs at the front.
        let hob = Entity()
        kit.part(kit.roundBox, KitchenMaterial.enamel(tint: HexColor(0x2A2B2E)), size: [910, 6, 910],
                 at: [0, 3, 0], in: hob)
        kit.part(kit.box, KitchenMaterial.steelBrushed, size: [920, 4, 920], at: [0, 1.5, 0], in: hob)
        hob.position = Race3DScene.world(Self.panCentre, y: 0)
        KitchenProps.castsShadows(hob, false)
        kit.root.addChild(hob)
        // (In the hob's corner away from the road and the pan.)
        for (i, offset) in [Vec2(-400, -280), Vec2(-360, -340), Vec2(-310, -390)].enumerated() {
            let knob = Entity()
            kit.part(kit.cylinder, KitchenMaterial.steel, size: [22, 10, 22], at: [0, 11, 0], in: knob)
            kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0x2A2B2E)), size: [4, 4, 18], at: [0, 17, 0],
                     in: knob)
            knob.position = Race3DScene.world(Self.panCentre + offset, y: 0)
            knob.orientation = simd_quatf(angle: Float(i) * 0.4, axis: [0, 1, 0])
            KitchenProps.castsShadows(knob, false)
            kit.root.addChild(knob)
            knobs.append(knob)
        }

        // The burner's ring, glowing once the stove is on, and its little flames round the pan's base.
        let ring = Entity()
        if let mesh = KitchenProps.lathe(profile: [[455, 7], [478, 7], [478, 9], [455, 9]], segments: 48) {
            ring.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlit(HexColor(0xFF7A2E))]))
        }
        ring.position = Race3DScene.world(Self.panCentre, y: 0)
        kit.root.addChild(ring)
        Race3DScene.setEnabled(ring, false)
        glow = ring
        // The hot pan's oil: a thin golden spill with an organic edge and sizzling bubbles, over the pan's road.
        let oil = RaceSpill.road(kit, from: 0.334, to: 0.548, halfWidth: 55, lateral: 3, kind: .lemonade,
                                 colour: KitchenPalette.butter.mixed(with: KitchenPalette.syrup, amount: 0.25), seed: 23,
                                 lift: 0.2, reach: kit.course.track.halfWidth - 1)
        KitchenProps.castsShadows(oil, false)
        kit.root.addChild(oil)
        Race3DScene.setEnabled(oil, false)
        sizzle = oil
        let blue = KitchenMaterial.unlit(HexColor(0x4E8BFF), opacity: 0.85)
        // (Not where the road goes over the pan's rim: about -49° on the way in, 140° on the way out.)
        for i in 0..<20 {
            let a = Float(i) / 20 * 2 * .pi
            let degrees = a * 180 / .pi
            let clear = [-49 + 360, 140].allSatisfy { gate -> Bool in
                let d = abs((degrees - Float(gate) + 540).truncatingRemainder(dividingBy: 360) - 180)
                return d > 25
            }
            guard clear else { continue }
            let tongue = Entity()
            kit.part(kit.sphere, blue, size: [9, 22, 9], at: [0, 18, 0], in: tongue)
            tongue.position = Race3DScene.world(Self.panCentre, y: 0) + [cos(a) * 468, 0, sin(a) * 468]
            kit.root.addChild(tongue)
            Race3DScene.setEnabled(tongue, false)
            tongues.append(tongue)
        }

        // The frying pan: a wide cast-iron skillet, its floor the road's height, its rim above the road's rails.
        let pan = Entity()
        let iron = KitchenMaterial.matteFood(KitchenPalette.castIron)
        let profile: [SIMD2<Float>] = [[0, 9], [420, 9], [440, 45], [Self.panRim, 82], [Self.panRim + 7, 84],
                                       [Self.panRim - 6, 86], [436, 50], [430, 30], [0, 30]]
        if let mesh = KitchenProps.lathe(profile: profile, segments: 64) {
            pan.addChild(ModelEntity(mesh: mesh, materials: [iron]))
        }
        // Onions frying in the middle (hiding the inner rail), with a few chopped carrots and peppers.
        let onion = KitchenMaterial.glazedFood(HexColor(0xE8C27A))
        kit.part(kit.sphere, onion, size: [168, 42, 168], at: [0, 30, 0], in: pan)
        let bits = [carrot, HexColor(0x6FA84A), HexColor(0xC8402E), HexColor(0xF2DFA6)]
        for i in 0..<22 {
            let a = Float(i) * 2.4
            let r = Float(30 + (i * 53) % 120)
            let lift = 42 * sqrt(max(0, 1 - (r / 168) * (r / 168)))
            kit.part(kit.roundBox, KitchenMaterial.glazedFood(bits[i % bits.count]), size: [16, 9, 16],
                     at: [cos(a) * r, 30 + lift, sin(a) * r], in: pan,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        pan.position = Race3DScene.world(Self.panCentre, y: 0)
        KitchenProps.castsShadows(pan, false)
        kit.root.addChild(pan)

        // Steam over the pan once the stove is on.
        let white = KitchenMaterial.glazedFood(HexColor(0xF4F2EE), opacity: 0.55)
        for i in 0..<8 {
            let puff = Entity()
            kit.part(kit.sphere, white, size: [30, 24, 30], at: .zero, in: puff)
            let a = Float(i) * 0.8
            puff.position = Race3DScene.world(Self.panCentre, y: 80) + [cos(a) * 110, 0, sin(a) * 110]
            kit.root.addChild(puff)
            Race3DScene.setEnabled(puff, false)
            steam.append(puff)
        }

        // The pan's handle: rivets where it meets the pan, a hanging hole at its far end.
        let rivets = Entity()
        for z: Float in [-40, 40] {
            kit.part(kit.cylinder, KitchenMaterial.steel, size: [9, 4, 9], at: [0, 1, z], in: rivets)
        }
        kit.place(rivets, at: 0.56, lateral: 0)
        let hole = Entity()
        kit.part(kit.cylinder, KitchenMaterial.matteFood(HexColor(0x1E1E20)), size: [16, 2, 26], at: [0, 1, 0],
                 in: hole)
        kit.place(hole, at: 0.605, lateral: 0)

        // The upturned mixing bowl the handle rests on.
        let bowl = Entity()
        let outside: [SIMD2<Float>] = [[0, 0], [420, 0], [405, 48], [360, 86], [270, 106], [0, 110]]
        if let mesh = KitchenProps.lathe(profile: outside, segments: 64) {
            bowl.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.ceramic(tint: KitchenPalette.glazes[1])]))
        }
        bowl.position = Race3DScene.world(Self.bowlCentre, y: 0)
        KitchenProps.castsShadows(bowl, false)
        kit.root.addChild(bowl)

        // The wooden spoon's bowl, lying on the counter past where it comes down.
        let scoop = Entity()
        kit.part(kit.sphere, KitchenMaterial.wood(.light), size: [70, 14, 54], at: [0, 6, 0], in: scoop)
        DinnerCupArt.onWorktop(scoop, kit: kit, at: 0.8, lateral: -205)

        // Along the counter home: a kettle and a utensil crock.
        DinnerCupArt.onWorktop(KitchenProps.kettle(unit: u), kit: kit, at: 0.91, lateral: -230, turn: 0.4)
        DinnerCupArt.onWorktop(KitchenProps.utensilCrock(unit: u), kit: kit, at: 0.94, lateral: 225)
        DinnerCupArt.onWorktop(KitchenProps.pottedHerb(unit: u), kit: kit, at: 0.88, lateral: 240)
    }

    /// A whole carrot lying on its side, its leafy top at -x.
    private func carrotEntity(kit: RaceSceneKit) -> Entity {
        let e = Entity()
        let lie = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        kit.part(kit.cylinder, KitchenMaterial.matteFood(carrot), size: [14, 120, 14], at: [0, 14, 0], in: e,
                 turn: lie)
        kit.part(kit.sphere, KitchenMaterial.matteFood(carrot), size: [10, 10, 10], at: [60, 12, 0], in: e)
        for i in 0..<3 {
            kit.part(kit.cylinder, KitchenMaterial.matteFood(KitchenPalette.leaf), size: [3, 50, 3],
                     at: [-78, 18 + Float(i) * 3, Float(i - 1) * 6], in: e,
                     turn: simd_quatf(angle: .pi / 2 + Float(i - 1) * 0.25, axis: [0, 0, 1]))
        }
        return e
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case DinnerCup.Look.knife: return knife(trap, kit: kit)
        case DinnerCup.Look.shaker: return shaker(kit: kit)
        case DinnerCup.Look.spatula: return spatula(kit: kit)
        case DinnerCup.Look.flame: return flame(kit: kit)
        case DinnerCup.Look.oil: return oil(kit: kit)
        default: return nil
        }
    }

    /// A chef's knife across the road, its blade's edge at the origin, its handle (and the hand on it) off the
    /// road on the hazard's own side.
    private func knife(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let side: Float = trap.hazard.lateral < 0 ? -1 : 1
        let reach = Float(trap.hazard.halfWidth)
        let blade = Entity()
        blade.name = "blade"
        kit.part(kit.box, KitchenMaterial.steel, size: [3, 30, reach * 2 + 20], at: [0, 15, 0], in: blade)
        kit.part(kit.box, KitchenMaterial.steelBrushed, size: [5, 6, reach * 2 + 20], at: [0, 31, 0], in: blade)
        kit.part(kit.roundBox, KitchenMaterial.wood(.dark), size: [10, 16, 70], at: [0, 26, side * (reach + 45)],
                 in: blade)
        for z: Float in [-20, 0, 20] {
            kit.part(kit.cylinder, KitchenMaterial.steel, size: [4, 11, 4], at: [0, 26, side * (reach + 45) + z],
                     in: blade, turn: simd_quatf(angle: .pi / 2, axis: [0, 0, 1]))
        }
        // The hand gripping the handle, the sleeve rising up and away from the road.
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
        kit.part(kit.roundBox, skin, size: [24, 22, 46], at: [0, 38, side * (reach + 48)], in: blade)
        let lean = simd_quatf(angle: side * 0.6, axis: [1, 0, 0])
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xD9573B)), size: [22, 200, 22],
                 at: [0, 140, side * (reach + 110)], in: blade, turn: lean)
        root.addChild(blade)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A hand holding a red-capped spice jar upside down, chilli flakes (a child named "flakes") under it.
    private func shaker(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        // Upside down: its lid at the bottom, about 16 up.
        let jar = KitchenProps.jar(unit: DinnerCupArt.unit, fill: HexColor(0xB8321F), level: 0.6, height: 14, radius: 5)
        jar.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
        jar.position = [0, 100, 0]
        root.addChild(jar)
        let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
        kit.part(kit.roundBox, skin, size: [40, 50, 70], at: [0, 72, -20], in: root)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0x4C78B0)), size: [26, 220, 26], at: [0, 150, -120],
                 in: root, turn: simd_quatf(angle: -0.9, axis: [1, 0, 0]))
        let flakes = Entity()
        flakes.name = "flakes"
        let red = KitchenMaterial.matteFood(HexColor(0xC8402E))
        for i in 0..<18 {
            let a = Float(i) * 2.1
            let r = Float(4 + (i * 7) % 28)
            kit.part(kit.box, red, size: [5, 2, 4], at: [cos(a) * r, Float((i * 13) % 60), sin(a) * r], in: flakes,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        root.addChild(flakes)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A giant spatula, its blade flat on the road at the origin, its handle rising up and back over the left.
    private func spatula(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let black = KitchenMaterial.toyPaint(HexColor(0x2A2B2E))
        kit.part(kit.roundBox, black, size: [34, 4, 60], at: [0, 2, 0], in: root)
        for z: Float in [-18, -6, 6, 18] {
            kit.part(kit.box, KitchenMaterial.matteFood(HexColor(0x1A1A1C)), size: [22, 5, 3], at: [0, 2.5, z],
                     in: root)
        }
        let lean = simd_quatf(angle: -0.8, axis: [1, 0, 0])
        kit.part(kit.cylinder, black, size: [8, 200, 8], at: [0, 72, -90], in: root, turn: lean)
        kit.part(kit.cylinder, KitchenMaterial.wood(.dark), size: [12, 90, 12], at: [0, 175, -210], in: root,
                 turn: lean)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A gas flame: a blue base and an orange tip, scaled up from the road (child "flame").
    private func flame(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let flame = Entity()
        flame.name = "flame"
        kit.part(kit.sphere, KitchenMaterial.unlit(HexColor(0x4E8BFF), opacity: 0.8), size: [26, 34, 26],
                 at: [0, 22, 0], in: flame)
        kit.part(kit.sphere, KitchenMaterial.unlit(HexColor(0xFFB347), opacity: 0.85), size: [18, 40, 18],
                 at: [0, 56, 0], in: flame)
        kit.part(kit.sphere, KitchenMaterial.unlit(HexColor(0xFFE29A), opacity: 0.8), size: [9, 22, 9],
                 at: [0, 88, 0], in: flame)
        root.addChild(flame)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Spitting oil: a few droplets (children named "drop0"...), bubbling on the road before they spit.
    private func oil(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let gold = KitchenMaterial.glazedFood(HexColor(0xE9B44C), opacity: 0.9)
        for i in 0..<6 {
            let drop = Entity()
            drop.name = "drop\(i)"
            kit.part(kit.sphere, gold, size: [7, 7, 7], at: .zero, in: drop)
            root.addChild(drop)
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let t = Float(through)
        switch trap.hazard.look {
        case DinnerCup.Look.knife:
            // Resting a little above the board, raised high as it warns, chopping down and staying down while it
            // acts.
            Race3DScene.setEnabled(object, true)
            var y: Float = 70 + Float(sin(time * 1.3)) * 4
            switch phase {
            case .idle: break
            case .warning: y = 70 + 90 * t * t * (3 - 2 * t) + Float(sin(time * 24)) * 2 * t
            case .acting: y = t < 0.15 ? 160 * (1 - t / 0.15) : (t > 0.85 ? 70 * (t - 0.85) / 0.15 : 0)
            }
            object.position = [0, y, 0]
        case DinnerCup.Look.shaker:
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                let e = t * t * (3 - 2 * t)
                object.position = [Float(sin(time * 9)) * 6 * t, 320 - 200 * e, 0]
                if let flakes = object.findEntity(named: "flakes") { Race3DScene.setEnabled(flakes, false) }
            case .acting:
                Race3DScene.setEnabled(object, true)
                object.position = [Float(sin(time * 30)) * 14, 110, 0]
                if let flakes = object.findEntity(named: "flakes") {
                    Race3DScene.setEnabled(flakes, true)
                    // Falling from the jar's lid to the road, over and over.
                    let fall = Float((time * 2.5).truncatingRemainder(dividingBy: 1))
                    flakes.position = [0, 10 - fall * 130, 0]
                }
            }
        case DinnerCup.Look.spatula:
            // Sweeps across from the pan's wall in toward the onions in the middle (the way its shove goes).
            let reach = Float(trap.hazard.halfWidth) + 40
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                object.position = [Float(sin(time * 14)) * 3 * t, 30 * (1 - t), -reach]
            case .acting:
                Race3DScene.setEnabled(object, true)
                object.position = [0, 0, -reach + 2 * reach * t]
            }
        case DinnerCup.Look.flame:
            guard let flame = object.findEntity(named: "flame") else { return false }
            let flicker = 1 + Float(sin(time * 31)) * 0.08 + Float(sin(time * 17)) * 0.06
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                let s = 0.15 + 0.2 * t
                flame.scale = [s * flicker, s * flicker, s * flicker]
            case .acting:
                Race3DScene.setEnabled(object, true)
                let s = t < 0.2 ? 0.35 + 0.65 * t / 0.2 : 1
                flame.scale = [s * flicker, s * flicker * 1.1, s * flicker]
            }
        case DinnerCup.Look.oil:
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning, .acting:
                Race3DScene.setEnabled(object, true)
                for i in 0..<6 {
                    guard let drop = object.findEntity(named: "drop\(i)") else { continue }
                    let a = Float(i) * 1.05
                    let r = Float(6 + (i * 11) % 20)
                    if phase == .warning {
                        // Bubbling: swelling and popping on the road.
                        let s = 0.6 + 0.5 * Float(abs(sin(time * 9 + Double(i))))
                        drop.position = [cos(a) * r, 2, sin(a) * r]
                        drop.scale = [s, 0.5 * s, s]
                    } else {
                        // Spitting up and falling back, outward.
                        let h = 4 * t * (1 - t)
                        drop.position = [cos(a) * (r + 30 * t), 2 + 70 * h, sin(a) * (r + 30 * t)]
                        drop.scale = [1, 1, 1]
                    }
                }
            }
        default:
            return false
        }
        return true
    }

    // MARK: The stove coming on

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        var warming = false
        var on = false
        if let at = events.onStep(0), time > 0 {
            if events.step >= at { on = true } else { warming = true }
        }
        // The knobs turn as it clicks on.
        for (i, knob) in knobs.enumerated() {
            let base = Float(i) * 0.4
            knob.orientation = simd_quatf(angle: base + (on || warming ? -1.2 : 0), axis: [0, 1, 0])
        }
        // The ring flickers while it lights, then glows.
        if let glow {
            let lit = on || (warming && sin(displayTime * 20) > 0.2)
            Race3DScene.setEnabled(glow, lit)
        }
        if let sizzle, sizzle.isEnabled != on { Race3DScene.setEnabled(sizzle, on) }
        for (i, tongue) in tongues.enumerated() {
            Race3DScene.setEnabled(tongue, on)
            guard on else { continue }
            let s = 1 + Float(sin(displayTime * 19 + Double(i) * 1.3)) * 0.18
            tongue.scale = [1, s, 1]
        }
        for (i, puff) in steam.enumerated() {
            Race3DScene.setEnabled(puff, on)
            guard on else { continue }
            // Rising, swelling and thinning out, one after another.
            let cycle = (displayTime * 0.35 + Double(i) / Double(steam.count)).truncatingRemainder(dividingBy: 1)
            let a = Float(i) * 0.8
            let r: Float = 110 + Float(cycle) * 30
            puff.position = Race3DScene.world(Self.panCentre, y: 70 + Float(cycle) * 220) + [cos(a) * r, 0, sin(a) * r]
            let s = 0.6 + Float(cycle) * 1.2
            puff.scale = [s, s, s]
        }
    }
}
// MARK: - 3. Dinner Table

/// Dinner Table: place settings along both sides of the road (plates of dinner, glasses), the gravy boat by the
/// right-hand straight, a round carving board with the roast chicken in the middle of the table, candles, the salt
/// and pepper, and the bread basket under the jump. Diners' forks stab at their plates, the gravy boat pours across
/// the road, arms reach over for the salt, and once seconds go round the gravy puddle by the boat stays.
@MainActor
final class DinnerTableArt: RaceSceneArt {
    /// The carving board's middle: the centre of the scene's corner at (250, 900), radius 280.
    static let boardCentre = Vec2(-30, 620)
    /// The board's flat top reaches this far; its bevel runs out to `boardRim` at the cloth.
    static let boardTop: Float = 380
    static let boardRim: Float = 445

    /// The gravy puddle by the boat, shown once seconds have gone round.
    private var puddle: [Entity] = []
    private var flames: [Entity] = []
    private let gravy = HexColor(0x7A4A26)
    private let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))

    override func build(in kit: RaceSceneKit) {
        let u = DinnerCupArt.unit

        // Place settings down both sides: a dinner plate with dinner on it, a glass beside it.
        let settings: [(Double, Double)] = [(0.06, -240), (0.12, 240), (0.165, -240), (0.03, 240),
                                            (0.63, 240), (0.66, -240), (0.555, -250)]
        for (i, (f, lateral)) in settings.enumerated() {
            let setting = Entity()
            let plate = KitchenProps.plate(unit: u, tint: i % 2 == 0 ? KitchenPalette.ceramic : KitchenPalette.glazes[0])
            setting.addChild(plate)
            addDinner(to: setting, kit: kit, seed: i)
            let glass = waterGlass(kit: kit)
            glass.position = [70, 0, Float(lateral < 0 ? -1 : 1) * 70]
            setting.addChild(glass)
            DinnerCupArt.onWorktop(setting, kit: kit, at: f, lateral: lateral, turn: Float(i) * 0.4)
        }

        // The gravy boat on its saucer by the right-hand straight.
        let boat = gravyBoat(kit: kit)
        DinnerCupArt.onWorktop(boat, kit: kit, at: 0.28, lateral: 215, turn: .pi)

        // The gravy puddle by the boat (once seconds go round): one long glossy spill with a raised dark rim, a
        // lighter middle, drips over its edges and beads of fat (`RaceSpill`).
        let spill = RaceSpill.road(kit, from: 0.246, to: 0.314, halfWidth: 62, lateral: 4, kind: .gravy,
                                   colour: gravy, seed: 31)
        KitchenProps.castsShadows(spill, false)
        kit.root.addChild(spill)
        Race3DScene.setEnabled(spill, false)
        puddle.append(spill)

        // The carving board with the roast chicken, in the middle of the table.
        let board = Entity()
        let profile: [SIMD2<Float>] = [[0, 0], [Self.boardRim, 0], [Self.boardRim, 4], [Self.boardTop, 20], [0, 20]]
        if let mesh = KitchenProps.lathe(profile: profile, segments: 64) {
            board.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.wood(.light, grain: true)]))
        }
        // The juice groove round the top, inside the road.
        if let mesh = KitchenProps.lathe(profile: [[176, 20.3], [186, 20.3], [186, 20.5], [176, 20.5]], segments: 48) {
            board.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.wood(.dark)]))
        }
        addRoast(to: board, kit: kit)
        board.position = Race3DScene.world(Self.boardCentre, y: 0)
        KitchenProps.castsShadows(board, false)
        kit.root.addChild(board)

        // Candles and the salt and pepper in the middle of the table, well inside the road.
        for (i, spot) in [Vec2(-420, 260), Vec2(260, -120), Vec2(-560, -120)].enumerated() {
            let candle = Entity()
            kit.part(kit.cylinder, KitchenMaterial.steel, size: [26, 8, 26], at: [0, 4, 0], in: candle)
            kit.part(kit.cylinder, KitchenMaterial.steel, size: [6, 60, 6], at: [0, 38, 0], in: candle)
            kit.part(kit.cylinder, KitchenMaterial.matteFood(HexColor(0xF3ECDD)), size: [9, 110, 9],
                     at: [0, 123, 0], in: candle)
            let flame = Entity()
            kit.part(kit.sphere, KitchenMaterial.unlit(HexColor(0xFFC861), opacity: 0.9), size: [5, 11, 5],
                     at: .zero, in: flame)
            flame.position = [0, 186, 0]
            candle.addChild(flame)
            flames.append(flame)
            candle.position = Race3DScene.world(spot, y: 0)
            candle.orientation = simd_quatf(angle: Float(i), axis: [0, 1, 0])
            kit.root.addChild(candle)
        }
        for (spot, tint) in [(Vec2(-520, 560), KitchenPalette.chalk), (Vec2(-500, 500), HexColor(0x2A2B2E))] {
            let shaker = KitchenProps.saltShaker(unit: u, tint: tint)
            shaker.position = Race3DScene.world(spot, y: 0)
            KitchenProps.castsShadows(shaker, false)
            kit.root.addChild(shaker)
        }

        // The bread basket under the jump, rolls piled in it.
        let basket = Entity()
        let wicker = KitchenMaterial.wood(.light)
        if let mesh = KitchenProps.lathe(profile: [[0, 0], [70, 0], [92, 26], [96, 26], [74, 2], [0, 2]], segments: 32) {
            basket.addChild(ModelEntity(mesh: mesh, materials: [wicker]))
        }
        let crust = KitchenMaterial.glazedFood(HexColor(0xC98A4B))
        for i in 0..<6 {
            let a = Float(i) * 1.05
            kit.part(kit.sphere, crust, size: [22, 15, 18], at: [cos(a) * 38, 18, sin(a) * 38], in: basket,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        kit.part(kit.sphere, crust, size: [24, 16, 20], at: [0, 26, 0], in: basket)
        basket.scale = [0.45, 1, 1.5]
        DinnerCupArt.onWorktop(basket, kit: kit, at: (DinnerCup.DinnerTable.gap.from + DinnerCup.DinnerTable.gap.to) / 2,
                               lateral: 0)

        // A napkin's folded corner hanging off the stack before the jump, on the outside.
        let napkin = Entity()
        kit.part(kit.box, KitchenMaterial.linen(tint: HexColor(0x8C2A33)), size: [120, 2, 70], at: [0, 21, 0], in: napkin,
                 turn: simd_quatf(angle: 0.6, axis: [1, 0, 0]))
        DinnerCupArt.onWorktop(napkin, kit: kit, at: 0.755, lateral: 99)
    }

    /// Dinner on a plate: mash, peas and a slice of meat, varied by `seed`.
    private func addDinner(to setting: Entity, kit: RaceSceneKit, seed: Int) {
        kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xF2E3B3)), size: [26, 14, 26],
                 at: [-18, 9, 12], in: setting)
        kit.part(kit.roundBox, KitchenMaterial.glazedFood(HexColor(0x8A4B32)), size: [40, 7, 26],
                 at: [16, 8, -10], in: setting, turn: simd_quatf(angle: Float(seed) * 0.7, axis: [0, 1, 0]))
        let pea = KitchenMaterial.glazedFood(HexColor(0x6FA84A))
        for i in 0..<7 {
            let a = Float(i * 2 + seed)
            kit.part(kit.sphere, pea, size: [4, 4, 4], at: [10 + cos(a) * 12, 7, 22 + sin(a) * 8], in: setting)
        }
    }

    /// A clear water glass, its base at the origin.
    private func waterGlass(kit: RaceSceneKit) -> Entity {
        let e = Entity()
        let glass = KitchenMaterial.glazedFood(HexColor(0xDCEAF0), opacity: 0.35)
        if let mesh = KitchenProps.lathe(profile: [[0, 0], [20, 0], [24, 70], [21, 70], [17, 3], [0, 3]], segments: 24) {
            e.addChild(ModelEntity(mesh: mesh, materials: [glass]))
        }
        kit.part(kit.cylinder, KitchenMaterial.glazedFood(HexColor(0xCFE6F2), opacity: 0.4), size: [19, 40, 19],
                 at: [0, 25, 0], in: e)
        return e
    }

    /// The gravy boat on its saucer: its spout toward +x, its handle toward -x.
    private func gravyBoat(kit: RaceSceneKit) -> Entity {
        let e = Entity()
        let china = KitchenMaterial.ceramic(tint: KitchenPalette.ceramic)
        kit.part(kit.cylinder, china, size: [70, 4, 46], at: [0, 2, 0], in: e)
        kit.part(kit.sphere, china, size: [52, 28, 30], at: [0, 26, 0], in: e)
        kit.part(kit.sphere, china, size: [20, 8, 12], at: [52, 44, 0], in: e)
        kit.part(kit.cylinder, china, size: [5, 30, 5], at: [-52, 40, 0], in: e,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        kit.part(kit.sphere, KitchenMaterial.glazedFood(gravy), size: [46, 4, 24], at: [0, 46, 0], in: e)
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// The roast chicken in the middle of the board, roast potatoes round it.
    private func addRoast(to board: Entity, kit: RaceSceneKit) {
        let roast = KitchenMaterial.glazedFood(HexColor(0xC9853F))
        kit.part(kit.sphere, roast, size: [95, 62, 75], at: [0, 70, 0], in: board)
        for z: Float in [-1, 1] {
            kit.part(kit.sphere, roast, size: [30, 22, 22], at: [70, 64, z * 50], in: board,
                     turn: simd_quatf(angle: z * 0.5, axis: [0, 1, 0]))
            kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xF3ECDD)), size: [8, 8, 8], at: [98, 66, z * 58],
                     in: board)
        }
        let potato = KitchenMaterial.glazedFood(HexColor(0xD9A23A))
        for i in 0..<10 {
            let a = Float(i) * 0.63
            kit.part(kit.sphere, potato, size: [17, 13, 15], at: [cos(a) * 135, 30, sin(a) * 135], in: board,
                     turn: simd_quatf(angle: a, axis: [0, 1, 0]))
        }
        let herb = KitchenMaterial.matteFood(KitchenPalette.leaf)
        for i in 0..<5 {
            let a = Float(i) * 1.3 + 0.3
            kit.part(kit.sphere, herb, size: [9, 3, 6], at: [cos(a) * 112, 25, sin(a) * 112], in: board)
        }
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case DinnerCup.Look.fork: return fork(trap, kit: kit)
        case DinnerCup.Look.gravyPour: return pour(kit: kit)
        case DinnerCup.Look.reachingHand: return reachingArm(trap, kit: kit)
        default: return nil
        }
    }

    /// A hand holding a fork tines-down over the origin, the arm rising away on the hazard's own side.
    private func fork(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let side: Float = trap.hazard.lateral < 0 ? -1 : 1
        let fork = Entity()
        fork.name = "fork"
        for z: Float in [-12, -4, 4, 12] {
            kit.part(kit.box, KitchenMaterial.steel, size: [3, 40, 3], at: [0, 20, z], in: fork)
        }
        kit.part(kit.box, KitchenMaterial.steel, size: [4, 8, 30], at: [0, 42, 0], in: fork)
        let tilt = simd_quatf(angle: side * 0.5, axis: [1, 0, 0])
        kit.part(kit.box, KitchenMaterial.steel, size: [5, 110, 8], at: [0, 92, side * 26], in: fork, turn: tilt)
        kit.part(kit.roundBox, skin, size: [26, 30, 34], at: [0, 140, side * 52], in: fork)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0x6E8B3D)), size: [17, 200, 17],
                 at: [0, 225, side * 125], in: fork, turn: simd_quatf(angle: side * 0.7, axis: [1, 0, 0]))
        root.addChild(fork)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// The gravy boat held over the road (child "boat", spout toward -z), its stream ("stream") and the pool it
    /// leaves ("pool").
    private func pour(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let boat = gravyBoat(kit: kit)
        boat.name = "boat"
        // Spout toward the road's left, held by a hand on the handle.
        boat.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        kit.part(kit.roundBox, skin, size: [30, 26, 30], at: [-62, 40, 0], in: boat)
        let holder = Entity()
        holder.addChild(boat)
        holder.name = "holder"
        root.addChild(holder)
        let stream = Entity()
        stream.name = "stream"
        kit.part(kit.cylinder, KitchenMaterial.glazedFood(gravy), size: [5, 1, 5], at: [0, 0.5, 0], in: stream)
        root.addChild(stream)
        let pool = Entity()
        pool.name = "pool"
        kit.part(kit.sphere, KitchenMaterial.glazedFood(gravy, opacity: 0.92), size: [34, 1.2, 60], at: .zero, in: pool)
        root.addChild(pool)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// An arm reaching across the road from the side it comes from (against its shove), hand open.
    private func reachingArm(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let arm = Entity()
        arm.name = "arm"
        // Built reaching toward -z; the animation turns it round for an arm from the other side.
        kit.part(kit.roundBox, skin, size: [34, 14, 40], at: [0, 14, 0], in: arm)
        for k in 0..<4 {
            kit.part(kit.roundBox, skin, size: [7, 6, 22], at: [(Float(k) - 1.5) * 8, 12, -28], in: arm)
        }
        kit.part(kit.cylinder, skin, size: [14, 40, 14], at: [0, 18, 36], in: arm,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xD9573B)), size: [19, 220, 19], at: [0, 50, 160],
                 in: arm, turn: simd_quatf(angle: .pi / 2 - 0.25, axis: [1, 0, 0]))
        root.addChild(arm)
        KitchenProps.castsShadows(root, false)
        return root
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let t = Float(through)
        switch trap.hazard.look {
        case DinnerCup.Look.fork:
            // Hovering over the diner's plate side, raised as it warns, stabbing down and pulling back out.
            Race3DScene.setEnabled(object, true)
            var y: Float = 90 + Float(sin(time * 1.1)) * 5
            switch phase {
            case .idle: break
            case .warning: y = 90 + 60 * t * t * (3 - 2 * t) + Float(sin(time * 22)) * 2 * t
            case .acting: y = t < 0.12 ? 150 * (1 - t / 0.12) : (t > 0.8 ? 90 * (t - 0.8) / 0.2 : 0)
            }
            object.position = [0, y, 0]
        case DinnerCup.Look.gravyPour:
            guard let holder = object.findEntity(named: "holder"), let stream = object.findEntity(named: "stream"),
                  let pool = object.findEntity(named: "pool") else { return false }
            let reach = Float(trap.hazard.halfWidth)
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                // Swung in over the road's right, tipping more and more, a drip forming.
                Race3DScene.setEnabled(object, true)
                let e = t * t * (3 - 2 * t)
                let z = reach + 120 - 120 * e
                holder.position = [0, 120, z]
                holder.orientation = simd_quatf(angle: -0.35 * e, axis: [1, 0, 0])
                Race3DScene.setEnabled(stream, false)
                Race3DScene.setEnabled(pool, true)
                pool.position = [0, 0.5, z - 40]
                pool.scale = [0.25 * e, 1, 0.2 * e]
            case .acting:
                // Pouring as it is carried across the road, the gravy pooling behind it.
                Race3DScene.setEnabled(object, true)
                let z = reach - 2 * reach * t
                holder.position = [0, 120, z]
                holder.orientation = simd_quatf(angle: -0.6, axis: [1, 0, 0])
                Race3DScene.setEnabled(stream, t < 0.85)
                stream.position = [0, 0, z - 40]
                stream.scale = [1, 105, 1]
                Race3DScene.setEnabled(pool, true)
                pool.position = [0, 0.5, (reach + z - 40) / 2]
                pool.scale = [1, 1, max(0.2, (reach - z + 40) / 120)]
            }
        case DinnerCup.Look.reachingHand:
            guard let arm = object.findEntity(named: "arm") else { return false }
            // It sweeps the way it shoves: from the side opposite its push, across and back out.
            var way: Float = 1
            if case let .knock(speed) = trap.hazard.effect, speed < 0 { way = -1 }
            let reach = Float(trap.hazard.halfWidth) + 50
            arm.orientation = simd_quatf(angle: way > 0 ? .pi : 0, axis: [0, 1, 0])
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                let e = t * t * (3 - 2 * t)
                object.position = [Float(sin(time * 12)) * 3 * t, 60 * (1 - e), -way * (reach + 80 * (1 - e))]
            case .acting:
                Race3DScene.setEnabled(object, true)
                let s = t < 0.75 ? t / 0.75 : 1 - (t - 0.75) / 0.25
                object.position = [0, 0, -way * reach + way * 2 * reach * s]
            }
        default:
            return false
        }
        return true
    }

    // MARK: Seconds going round

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        var on = false
        if let at = events.onStep(0), time > 0, events.step >= at { on = true }
        for e in puddle { Race3DScene.setEnabled(e, on) }
        for (i, flame) in flames.enumerated() {
            let s = 1 + Float(sin(displayTime * 13 + Double(i) * 2.1)) * 0.12
            flame.scale = [1, s, 1]
        }
    }
}

// MARK: - 4. Cleanup

/// Cleanup: the washing up. The dish counter with dirty plates stacked by it (one rolls off across the road) and a
/// hand scraping leftovers; down the draining board into the sink, across the suds on a floating plate, sponge and
/// baking tray; the tap that comes on full on lap 2 or 3, its jet sweeping the road and leaving the steel wet;
/// through the drying rack with clean plates slotted in either side; and the tea towel wiping along the counter.
@MainActor
final class CleanupArt: RaceSceneArt {
    private let skin = KitchenMaterial.matteFood(KitchenPalette.skin.mixed(with: HexColor(0xC98A65), amount: 0.25))
    private let sleeve = KitchenMaterial.toyPaint(HexColor(0x3F7CC0))
    private let suds = HexColor(0xEAF3F9)
    private let leftovers = HexColor(0x8A4B32)
    private let rackBlue = HexColor(0x4F9AD6)
    /// The suds' top: a little under the floating things' tops, which ride on the road's height in the sink (12).
    private let sudsTop = Float(RaceTrackShape.deckTop) + 12 - 3
    /// Foam heaped along the sink's sides, bobbing.
    private var foam: [(entity: Entity, y: Float, phase: Double)] = []
    /// The water left on the draining board once the tap's been on full.
    private var wet: [Entity] = []

    override func build(in kit: RaceSceneKit) {
        let u = DinnerCupArt.unit
        let sink = DinnerCup.Cleanup.sink
        let lap = kit.scene.lapLength
        let steel = KitchenMaterial.steelBrushed

        // MARK: The sink

        // The suds: a white sheet over the whole basin, just under the tops of the things floating in it.
        DinnerCupArt.slabRun(from: sink.from, to: sink.to, lateral: 0, width: 300, height: 3, base: sudsTop - 3,
                             material: KitchenMaterial.matteFood(suds), kit: kit, fromWorktop: true)
        // The basin's sides, up from the worktop to just over the counter, outside the rails.
        let rim = Race3DScene.deckTop + 30 + 2
        for side in [-1.0, 1.0] {
            DinnerCupArt.slabRun(from: sink.from, to: sink.to, lateral: side * 160, width: 20, height: rim,
                                 material: steel, kit: kit, fromWorktop: true)
        }
        // Its ends: steel walls under the counter's edges (just below the road), so the counter reads as the
        // sink's rim.
        let under = Race3DScene.deckTop + 30 - 0.3
        for d in [sink.from * lap - 3, sink.to * lap + 3] {
            let wall = Entity()
            kit.part(kit.box, steel, size: [6, under, 340], at: [0, under / 2, 0], in: wall)
            var p = kit.roadPoint(distance: d, lateral: 0)
            p.y = 0
            wall.position = p
            wall.orientation = kit.roadTurn(at: d / lap)
            KitchenProps.castsShadows(wall, false)
            kit.root.addChild(wall)
        }
        // Foam heaped along both sides of the basin, clear of the road.
        let foamWhite = KitchenMaterial.unlit(HexColor(0xFBFDFF), opacity: 0.95)
        let foamBlue = KitchenMaterial.matteFood(HexColor(0xD6E8F4))
        var k = 0
        var f = sink.from + 0.003
        while f < sink.to - 0.002 {
            for side in [-1.0, 1.0] {
                let blob = Entity()
                let r = 9 + Float((k * 7) % 9)
                kit.part(kit.sphere, k % 3 == 0 ? foamBlue : foamWhite, size: [r * 1.4, r * 0.7, r], at: .zero,
                         in: blob)
                kit.part(kit.sphere, foamWhite, size: [r * 0.6, r * 0.5, r * 0.6], at: [r * 0.7, r * 0.3, 0],
                         in: blob)
                let lateral = side * (128 + Double((k * 13) % 18))
                var p = kit.roadPoint(at: f, lateral: lateral)
                p.y = sudsTop
                blob.position = p
                blob.orientation = kit.roadTurn(at: f)
                KitchenProps.castsShadows(blob, false)
                kit.root.addChild(blob)
                foam.append((blob, sudsTop, Double(k) * 0.9))
                k += 1
            }
            f += 0.0045
        }
        // A mug sunk in the suds by the right-hand side, its rim and handle just showing.
        let mug = KitchenProps.mug(unit: u, tint: KitchenPalette.glazes[2])
        mug.orientation = simd_quatf(angle: 0.5, axis: [0, 0, 1])
        let sunk = Entity()
        sunk.addChild(mug)
        mug.position = [0, -40, 0]
        var p = kit.roadPoint(at: sink.from + 0.02, lateral: 128)
        p.y = sudsTop
        sunk.position = p
        kit.root.addChild(sunk)

        // MARK: The dish counter

        // Dirty plates stacked by the road, leftovers on the top one; the plate that rolls across comes off the
        // stack by 0.07 (on the right, as its shove is to the left).
        for (i, (f, lateral)) in [(0.065, 235.0), (0.02, -235.0), (0.17, 240.0), (0.955, -230.0)].enumerated() {
            let stack = Entity()
            let n = 5 - i % 2
            for j in 0..<n {
                let plate = KitchenProps.plate(unit: u, tint: j % 2 == 0 ? KitchenPalette.ceramic : KitchenPalette.glazes[1])
                plate.position = [Float(j % 2) * 3 - 1.5, Float(j) * 1.6 * u, Float((j * 5) % 3) - 1]
                stack.addChild(plate)
            }
            let top = Float(n - 1) * 1.6 * u + 1.2 * u
            kit.part(kit.sphere, KitchenMaterial.glazedFood(leftovers), size: [26, 4, 18], at: [10, top, -8], in: stack)
            kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xF2E3B3)), size: [14, 6, 12], at: [-22, top, 14],
                     in: stack)
            DinnerCupArt.onWorktop(stack, kit: kit, at: f, lateral: lateral, turn: Float(i) * 0.8)
        }
        // The scraps bin the scraper fills, on the left by the scraper.
        let bin = Entity()
        if let mesh = KitchenProps.lathe(profile: [[0, 0], [44, 0], [50, 70], [46, 70], [41, 4], [0, 4]], segments: 28) {
            bin.addChild(ModelEntity(mesh: mesh, materials: [KitchenMaterial.enamel(tint: HexColor(0x6FA84A))]))
        }
        kit.part(kit.sphere, KitchenMaterial.glazedFood(leftovers), size: [40, 10, 40], at: [0, 62, 0], in: bin)
        kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xE07A3A)), size: [12, 6, 8], at: [12, 70, 6], in: bin)
        DinnerCupArt.onWorktop(bin, kit: kit, at: 0.135, lateral: -235)
        // Mugs waiting their turn on the right.
        for (i, f) in [0.105, 0.112].enumerated() {
            let m = KitchenProps.mug(unit: u, tint: KitchenPalette.glazes[i == 0 ? 0 : 3])
            DinnerCupArt.onWorktop(m, kit: kit, at: f, lateral: 215, turn: Float(i) * 2)
        }

        // MARK: The draining board and the tap side

        // Washing-up liquid and a dish brush on the right by the draining board.
        let bottle = Entity()
        kit.part(kit.roundBox, KitchenMaterial.glazedFood(HexColor(0x6CC04A), opacity: 0.9), size: [36, 110, 22],
                 at: [0, 55, 0], in: bottle)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [9, 14, 9], at: [0, 117, 0],
                 in: bottle)
        kit.part(kit.box, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [37, 34, 23], at: [0, 50, 0], in: bottle)
        DinnerCupArt.onWorktop(bottle, kit: kit, at: 0.225, lateral: 225)
        let brush = Entity()
        kit.part(kit.roundBox, KitchenMaterial.wood(.raw), size: [80, 10, 14], at: [0, 9, 0], in: brush)
        kit.part(kit.box, KitchenMaterial.toyPaint(HexColor(0xF2C14E)), size: [26, 12, 20], at: [46, 6, 0], in: brush)
        DinnerCupArt.onWorktop(brush, kit: kit, at: 0.4, lateral: 225, turn: 0.4)
        // The water the tap leaves on the steel: a wet spill either side of the sink with a beaded edge and long
        // glints, shown once it's been on full.
        for (k, range) in [(0.21, sink.from - 0.004), (sink.to + 0.004, 0.415)].enumerated() {
            let spill = RaceSpill.road(kit, from: range.0, to: range.1, halfWidth: 60, lateral: k == 0 ? -6 : 8,
                                       kind: .water, colour: HexColor(0xBFDDF0), seed: 70 + k, lift: 0.25)
            KitchenProps.castsShadows(spill, false)
            kit.root.addChild(spill)
            Race3DScene.setEnabled(spill, false)
            wet.append(spill)
        }

        // MARK: The drying rack

        // Blue plastic rack bases both sides, clean plates standing in them, and every so often an arch of the
        // rack's handle over the road.
        let plastic = KitchenMaterial.toyPaint(rackBlue)
        for side in [-1.0, 1.0] {
            DinnerCupArt.slabRun(from: 0.43, to: 0.69, lateral: side * 200, width: 110, height: 40, base: 0,
                                 material: plastic, kit: kit, fromWorktop: true)
        }
        var g = 0.436
        var j = 0
        while g < 0.688 {
            for side in [-1.0, 1.0] {
                let slot = Entity()
                let plate = KitchenProps.plate(unit: 3.4,
                                               tint: j % 3 == 0 ? KitchenPalette.glazes[1] : KitchenPalette.ceramic)
                // On edge, its face along the road (its axis turned from up to back along the road).
                plate.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
                plate.position = [1.1 * 3.4, 13 * 3.4, 0]
                slot.addChild(plate)
                // The rack's tines either side of it.
                for x: Float in [-7, 7] {
                    for z: Float in [-28, 28] {
                        kit.part(kit.cylinder, plastic, size: [2.5, 34, 2.5], at: [x, 17, z], in: slot)
                    }
                }
                var p = kit.roadPoint(at: g, lateral: side * 200)
                p.y = 40
                slot.position = p
                slot.orientation = kit.roadTurn(at: g)
                KitchenProps.castsShadows(slot, false)
                kit.root.addChild(slot)
            }
            g += 0.009
            j += 1
        }
        for a in [0.45, 0.53, 0.61, 0.68] {
            let arch = Entity()
            for z: Float in [-150, 150] {
                kit.part(kit.cylinder, plastic, size: [5, 150, 5], at: [0, 75, z], in: arch)
            }
            kit.part(kit.cylinder, plastic, size: [5, 300, 5], at: [0, 150, 0], in: arch,
                     turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
            DinnerCupArt.onWorktop(arch, kit: kit, at: a, lateral: 0)
        }

        // MARK: The tea towel

        // Yellow rubber gloves draped on the left, a folded towel pile on the right.
        let gloves = Entity()
        let yellow = KitchenMaterial.toyPaint(HexColor(0xF2C94C))
        for (i, z) in [Float(-22), 22].enumerated() {
            kit.part(kit.roundBox, yellow, size: [70, 10, 30], at: [0, 6, z], in: gloves,
                     turn: simd_quatf(angle: Float(i) * 0.3 - 0.15, axis: [0, 1, 0]))
            for q in 0..<4 {
                kit.part(kit.roundBox, yellow, size: [24, 7, 7], at: [44, 5, z + (Float(q) - 1.5) * 7], in: gloves)
            }
        }
        DinnerCupArt.onWorktop(gloves, kit: kit, at: 0.75, lateral: -225, turn: 0.3)
        let pile = Entity()
        for q in 0..<3 {
            kit.part(kit.roundBox, KitchenMaterial.linen(tint: q == 1 ? HexColor(0xD8402E) : KitchenPalette.linen),
                     size: [110, 12, 80], at: [Float(q) * 3, 6 + Float(q) * 12, 0], in: pile)
        }
        DinnerCupArt.onWorktop(pile, kit: kit, at: 0.86, lateral: 240, turn: 0.2)
    }

    // MARK: Platforms

    override func platform(_ raft: RaceSceneCourse.Raft, kit: RaceSceneKit) -> Entity? {
        let p = raft.platform
        let l = Float(p.halfLength), w = Float(p.halfWidth)
        let e = Entity()
        // Neighbouring platforms overlap along the road, and each bobs on its own: each kind sits a hair lower than
        // the last (plate, sponge, tray, and no two of a kind side by side) so their tops never fight.
        switch p.look {
        case DinnerCup.Look.floatingPlate:
            // A dinner plate stretched over the platform (wide enough to cover its corners), flattened so its rim
            // is only a low lip at the ends karts drive on and off, its well at the top.
            let unit = l / 13
            let plate = KitchenProps.plate(unit: unit, tint: KitchenPalette.glazes[1])
            plate.scale = [1.2, 0.3, 1.2 * w / l]
            plate.position = [0, -0.8 * unit * 0.3, 0]
            e.addChild(plate)
            kit.part(kit.sphere, KitchenMaterial.unlit(HexColor(0xFBFDFF), opacity: 0.9), size: [14, 6, 10],
                     at: [l * 0.3, -2, w * 1.2 + 10], in: e)
        case DinnerCup.Look.floatingSponge:
            // A yellow sponge with its green scourer on top.
            kit.part(kit.roundBox, KitchenMaterial.matteFood(HexColor(0xF2D04A)), size: [2 * l, 18, 2 * w],
                     at: [0, -13.8, 0], in: e)
            kit.part(kit.roundBox, KitchenMaterial.matteFood(HexColor(0x3E8E4A)), size: [2 * l * 0.98, 5, 2 * w * 0.98],
                     at: [0, -3.3, 0], in: e)
            for q in 0..<6 {
                let x = (Float(q) - 2.5) * l * 0.32
                kit.part(kit.sphere, KitchenMaterial.matteFood(HexColor(0xC9A73A)), size: [4, 4, 2],
                         at: [x, -12, w + 0.5], in: e)
            }
        case DinnerCup.Look.floatingTray:
            // A baking tray: its flat base, a low rim along its sides (its ends are open, where karts drive on
            // and off), baked-on bits here and there.
            kit.part(kit.box, KitchenMaterial.steelBrushed, size: [2 * l, 4, 2 * w], at: [0, -3.6, 0], in: e)
            for z in [-w, w] {
                kit.part(kit.box, KitchenMaterial.steelBrushed, size: [2 * l, 7, 3], at: [0, -1.1, z], in: e)
            }
            for q in 0..<4 {
                kit.part(kit.sphere, KitchenMaterial.glazedFood(HexColor(0x6B3A1E)), size: [12, 0.6, 8],
                         at: [(Float(q) - 1.5) * l * 0.45, -1.3, Float((q * 17) % 30) - 15], in: e)
            }
        default:
            return nil
        }
        KitchenProps.castsShadows(e, false)
        return e
    }

    // MARK: Hazards

    override func hazard(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity? {
        switch trap.hazard.look {
        case DinnerCup.Look.rollingPlate: return rollingPlate(kit: kit)
        case DinnerCup.Look.scraper: return sweepingHand(holding: .scraper, kit: kit)
        case DinnerCup.Look.wiper: return sweepingHand(holding: .towel, kit: kit)
        case DinnerCup.Look.rackHand: return rackHand(trap, kit: kit)
        case DinnerCup.Look.tapJet: return tap(trap, kit: kit)
        default: return nil
        }
    }

    /// The rolling plate's radius.
    private let plateRadius: Float = 26

    /// A plate on its edge, rolling across the road: its middle at the origin, inside a child named "spin".
    private func rollingPlate(kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let spin = Entity()
        spin.name = "spin"
        let unit = plateRadius / 13
        let plate = KitchenProps.plate(unit: unit)
        // Standing on edge, its face along the road, so it rolls across it.
        plate.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        plate.position = [1.1 * unit, 0, 0]
        spin.addChild(plate)
        // Leftovers smeared on its face, so the roll reads.
        kit.part(kit.sphere, KitchenMaterial.glazedFood(leftovers), size: [1.5, 9, 12], at: [0.2 * unit, 8, 4],
                 in: spin)
        root.addChild(spin)
        KitchenProps.castsShadows(root, false)
        return root
    }

    private enum Held { case scraper, towel }

    /// A hand reaching across the road holding a rubber scraper (blade down) or a bunched tea towel. Built
    /// reaching toward -z, the arm rising away toward +z; the animation turns it for an arm from the other side.
    private func sweepingHand(holding held: Held, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let arm = Entity()
        arm.name = "arm"
        switch held {
        case .scraper:
            // The scraper's red blade on the road, its white handle up into the fist.
            kit.part(kit.roundBox, KitchenMaterial.toyPaint(HexColor(0xD8402E)), size: [46, 26, 6], at: [0, 13, -24],
                     in: arm)
            kit.part(kit.cylinder, KitchenMaterial.toyPaint(KitchenPalette.chalk), size: [5, 40, 5], at: [0, 33, -5],
                     in: arm, turn: simd_quatf(angle: 1.22, axis: [1, 0, 0]))
            kit.part(kit.roundBox, skin, size: [26, 26, 30], at: [0, 40, 20], in: arm)
        case .towel:
            // A bunched tea towel flat on the road under the palm, its stripes along it.
            kit.part(kit.roundBox, KitchenMaterial.linen(tint: KitchenPalette.linen), size: [56, 14, 50],
                     at: [0, 7, -6], in: arm)
            kit.part(kit.box, KitchenMaterial.linen(tint: HexColor(0x2E5FA6)), size: [57, 14.5, 6], at: [0, 7, -14],
                     in: arm)
            kit.part(kit.roundBox, skin, size: [40, 14, 40], at: [0, 20, 0], in: arm)
            for q in 0..<4 {
                kit.part(kit.roundBox, skin, size: [7, 6, 20], at: [(Float(q) - 1.5) * 9, 18, -26], in: arm)
            }
        }
        kit.part(kit.cylinder, skin, size: [14, 40, 14], at: [0, 40, 36], in: arm,
                 turn: simd_quatf(angle: .pi / 2 - 0.6, axis: [1, 0, 0]))
        kit.part(kit.cylinder, sleeve, size: [19, 220, 19], at: [0, 110, 140], in: arm,
                 turn: simd_quatf(angle: .pi / 2 - 0.6, axis: [1, 0, 0]))
        root.addChild(arm)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A hand lowering a clean plate on its edge (its face along the road, as wide as the hazard) into the rack, the
    /// arm rising away on the hazard's own side. The plate's bottom edge at the origin, in a child named "holder".
    private func rackHand(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let side: Float = trap.hazard.lateral < 0 ? -1 : 1
        let holder = Entity()
        holder.name = "holder"
        let r = Float(trap.hazard.halfWidth)
        let unit = r / 13
        let plate = KitchenProps.plate(unit: unit, tint: KitchenPalette.glazes[1])
        // On edge, its face along the road.
        plate.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        plate.position = [1.1 * unit, r, 0]
        holder.addChild(plate)
        // The hand gripping its top edge, the arm rising away up and out on its own side.
        kit.part(kit.roundBox, skin, size: [30, 24, 20], at: [0, 2 * r + 6, 0], in: holder)
        let lean = simd_quatf(angle: side * 0.6, axis: [1, 0, 0])
        kit.part(kit.cylinder, skin, size: [13, 40, 13], at: [0, 2 * r + 30, side * 12], in: holder, turn: lean)
        kit.part(kit.cylinder, sleeve, size: [18, 200, 18], at: [0, 2 * r + 120, side * 70], in: holder, turn: lean)
        root.addChild(holder)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// How high the spout's mouth is over the road at the tap (the faucet stands on the worktop, 30 below).
    private static let spoutMouth = 182 - Float(RaceTrackShape.deckTop + 30)

    /// The tap on the right beyond the rail, its spout reaching out over the road: a faucet that's always there,
    /// its lever ("lever"), the jet ("jet") and the spray across the road ("spray").
    private func tap(_ trap: RaceSceneCourse.Trap, kit: RaceSceneKit) -> Entity {
        let root = Entity()
        let chrome = KitchenMaterial.steel
        let base = Float(trap.hazard.halfWidth) + 110
        // Stood on the worktop beyond the rail: the road here is 30 up, so the column starts below the origin.
        let low = -(Race3DScene.deckTop + 30)
        kit.part(kit.cylinder, chrome, size: [16, 30, 16], at: [0, low + 15, base], in: root)
        kit.part(kit.cylinder, chrome, size: [9, 170, 9], at: [0, low + 115, base], in: root)
        // The swan neck out over the road, ending in the spout over the road's right.
        kit.part(kit.cylinder, chrome, size: [8, 120, 8], at: [0, low + 200, base - 60], in: root,
                 turn: simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        kit.part(kit.sphere, chrome, size: [10, 10, 10], at: [0, low + 200, base], in: root)
        kit.part(kit.cylinder, chrome, size: [10, 18, 10], at: [0, low + 191, base - 120], in: root)
        let lever = Entity()
        lever.name = "lever"
        kit.part(kit.roundBox, chrome, size: [8, 8, 46], at: [0, 0, -18], in: lever)
        lever.position = [0, low + 150, base]
        root.addChild(lever)
        let water = KitchenMaterial.glazedFood(HexColor(0xBFE3F7), opacity: 0.7)
        // The jet: from the spout down to the road, sent sideways as it hits.
        let jet = Entity()
        jet.name = "jet"
        kit.part(kit.cylinder, water, size: [9, 1, 9], at: [0, 0.5, 0], in: jet)
        jet.position = [0, 0, base - 120]
        root.addChild(jet)
        let spray = Entity()
        spray.name = "spray"
        kit.part(kit.sphere, water, size: [26, 3, 0.5], at: .zero, in: spray)
        root.addChild(spray)
        KitchenProps.castsShadows(root, false)
        return root
    }

    override func animate(_ object: Entity, trap: RaceSceneCourse.Trap, phase: RaceSceneCourse.Phase,
                          through: Double, time: Double) -> Bool {
        let t = Float(through)
        switch trap.hazard.look {
        case DinnerCup.Look.rollingPlate:
            DinnerCupArt.animateRoller(object, trap: trap, radius: plateRadius, phase: phase, through: through,
                                       time: time)
        case DinnerCup.Look.scraper, DinnerCup.Look.wiper:
            guard let arm = object.findEntity(named: "arm") else { return false }
            // It sweeps the way it shoves: from the side opposite its push, across and back out.
            var way: Float = 1
            if case let .knock(speed) = trap.hazard.effect, speed < 0 { way = -1 }
            let reach = Float(trap.hazard.halfWidth) + 50
            arm.orientation = simd_quatf(angle: way > 0 ? .pi : 0, axis: [0, 1, 0])
            switch phase {
            case .idle:
                Race3DScene.setEnabled(object, false)
            case .warning:
                Race3DScene.setEnabled(object, true)
                let e = t * t * (3 - 2 * t)
                object.position = [Float(sin(time * 12)) * 3 * t, 60 * (1 - e), -way * (reach + 80 * (1 - e))]
            case .acting:
                Race3DScene.setEnabled(object, true)
                let s = t < 0.75 ? t / 0.75 : 1 - (t - 0.75) / 0.25
                object.position = [0, 0, -way * reach + way * 2 * reach * s]
            }
        case DinnerCup.Look.rackHand:
            // Held up over its slot, lifted as it warns, then pushed down into the road and drawn back out.
            Race3DScene.setEnabled(object, true)
            var y: Float = 110 + Float(sin(time * 1.3)) * 5
            switch phase {
            case .idle: break
            case .warning: y = 110 + 40 * t * t * (3 - 2 * t) + Float(sin(time * 20)) * 2 * t
            case .acting: y = t < 0.12 ? 150 * (1 - t / 0.12) : (t > 0.8 ? 110 * (t - 0.8) / 0.2 : 0)
            }
            object.findEntity(named: "holder")?.position = [0, y, 0]
        case DinnerCup.Look.tapJet:
            guard let lever = object.findEntity(named: "lever"), let jet = object.findEntity(named: "jet"),
                  let spray = object.findEntity(named: "spray") else { return false }
            // The faucet is always there; before the tap's been turned on full it's off and dry.
            Race3DScene.setEnabled(object, true)
            let reach = Float(trap.hazard.halfWidth)
            // Where the spout is across the road, and how high its mouth is over the road.
            let spout = Float(trap.hazard.halfWidth) + 110 - 120
            let mouth = Self.spoutMouth
            switch phase {
            case .idle:
                lever.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
                Race3DScene.setEnabled(jet, false)
                Race3DScene.setEnabled(spray, false)
            case .warning:
                // The lever swinging round, the tap spluttering a thin trickle.
                lever.orientation = simd_quatf(angle: -0.9 * t, axis: [0, 1, 0])
                Race3DScene.setEnabled(jet, true)
                jet.scale = [0.3 + 0.4 * t, mouth, 0.3 + 0.4 * t]
                Race3DScene.setEnabled(spray, false)
            case .acting:
                // Full on: a thick jet, its spray sheeting across the road to the left and back.
                lever.orientation = simd_quatf(angle: -0.9, axis: [0, 1, 0])
                Race3DScene.setEnabled(jet, true)
                jet.scale = [1.6, mouth, 1.6]
                Race3DScene.setEnabled(spray, true)
                let s = t < 0.7 ? t / 0.7 : 1
                let far = spout - (spout + reach) * s
                spray.position = [0, 1.5, (spout + far) / 2]
                spray.scale = [1 + Float(sin(time * 30)) * 0.08, 1, max(1, spout - far)]
            }
        default:
            return false
        }
        return true
    }

    // MARK: Seconds going round

    override func update(time: Double, displayTime: Double, events: RaceSceneMoment, kit: RaceSceneKit) {
        var on = false
        if let at = events.onStep(0), time > 0, events.step >= at { on = true }
        for e in wet { Race3DScene.setEnabled(e, on) }
        for blob in foam {
            blob.entity.position.y = blob.y + Float(sin(displayTime * 1.4 + blob.phase)) * 1.5
        }
    }
}
#endif
