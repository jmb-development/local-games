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
        kit.part(kit.roundBox, skin, size: [40, 14, 34], at: [0, 5, rimZ - 18], in: hand)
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
                              through: Double, time: Double, dropsOff: Bool = false) {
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
            // Over the open edge (the road's own half width) it drops away and is gone.
            let past = direction * z - (Float(RaceTracks.halfWidth) + radius * 0.4)
            if dropsOff, past > 0 {
                y -= past * past / 6
                if y < -90 { Race3DScene.setEnabled(e, false) }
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
    /// along the road (turned `turn` more).
    @discardableResult
    static func onWorktop(_ entity: Entity, kit: RaceSceneKit, at fraction: Double, lateral: Double,
                          turn: Float = 0) -> Entity {
        var p = kit.roadPoint(at: fraction, lateral: lateral)
        p.y = 0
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
        let crust = KitchenMaterial.matteFood(KitchenPalette.crust)
        let baguette = Entity()
        kit.part(kit.cylinder, crust, size: [16, 260, 16], at: [0, 130, 0], in: baguette)
        baguette.orientation = simd_quatf(angle: 0.35, axis: [0, 0, 1])
        let bagHolder = Entity()
        bagHolder.addChild(baguette)
        DinnerCupArt.onWorktop(bagHolder, kit: kit, at: 0.12, lateral: 176)
        let celery = Entity()
        for k in 0..<3 {
            kit.part(kit.cylinder, KitchenMaterial.matteFood(KitchenPalette.leaf), size: [6, 200, 6],
                     at: [Float(k) * 10 - 10, 100, 0], in: celery,
                     turn: simd_quatf(angle: Float(k - 1) * 0.12, axis: [1, 0, 0]))
        }
        DinnerCupArt.onWorktop(celery, kit: kit, at: 0.17, lateral: -172)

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
        let jam = Entity()
        kit.part(kit.cylinder, KitchenMaterial.glazedFood(HexColor(0xA3203A)), size: [30, 60, 30], at: [0, 30, 0],
                 in: jam)
        kit.part(kit.cylinder, KitchenMaterial.toyPaint(HexColor(0xE6B341)), size: [32, 10, 32], at: [0, 65, 0], in: jam)
        DinnerCupArt.onWorktop(jam, kit: kit, at: 0.98, lateral: 215)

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
            let dropsOff = trap.hazard.at > 0.4 && trap.hazard.at < 0.4755
            DinnerCupArt.animateRoller(object, trap: trap, radius: 17, phase: phase, through: through, time: time,
                                       dropsOff: dropsOff)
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
#endif
