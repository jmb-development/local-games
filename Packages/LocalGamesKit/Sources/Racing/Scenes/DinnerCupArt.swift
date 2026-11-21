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
#endif
