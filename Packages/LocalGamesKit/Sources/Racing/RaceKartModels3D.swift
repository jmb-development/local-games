#if os(iOS)
import SwiftUI
import RealityKit
import GameCore
import AppUI

/// The 3D karts: every `KartBuild` is a toy go-kart made from the same shared parts, with its kitchen body, wheels
/// and topping on top, so all of them get the same care and read as one family:
///
/// - **Chassis** (unsprung, does not lean): a deep-colour tray, two steel axles, a dark rubber bumper front and
///   back, two steel exhausts (where the boost flames come out) and a rear panel carrying the driver's shape mark on
///   a cream enamel plate, square to the chase camera, so colour is never the only cue.
/// - **Wheels**: a rubber tyre with tread blocks and a hub in the wheel part's food (bottle caps, cookies) or the
///   food itself as the tyre (meatballs, donuts) with a cap, each with an off-centre detail (lug nuts, chocolate
///   chips, herbs, sprinkles) so the turning is visible. The front pair steer; every wheel rolls with speed.
/// - **Body** (sprung: leans out of bends, squats on a boost, squashes on landing): the kitchen body in the
///   driver's bright toy paint with deep trims, a peg driver in a deep-colour suit and a cream helmet with a stripe
///   of their colour, a steering wheel that turns, and the topping.
///
/// The model's forward is +x (like a 2D kart at heading 0), +z is its right, it sits on y = 0; it is built about 28
/// long and 18 wide over the wheels and drawn at `displayScale` (about 22 by 14 on the road; the physics' collision
/// circle is `RacePhysics.carRadius`, 8.8). Wheels are 4 in radius (axles at y = 4), the
/// tray's top is at 4.2, roofs top out between 12 and 17 and the driver's helmet clears every roof by about a
/// helmet's height (`helmetClearance`), so the chase camera, behind and a little above, always sees the driver peg.
/// Each body has its own shape from behind (a flat box with a folded handle, a tall toaster, a flared cup, a long
/// boat with a loop handle, a plate under a dome), and anything mounted at the back stays below the helmet: from
/// the chase camera, a part 10 nearer the camera than the driver shows about 2 degrees lower on screen. Each build
/// and colour is built once (merged geometry, `RaceBatch`: one mesh per material per part) and cloned for every
/// kart that uses it.
@MainActor
enum KartModel {
    /// The parts of one kart that move.
    struct Rig {
        /// The whole model: add it to the kart's chassis entity.
        let model: Entity
        /// The sprung body (lean, pitch and squash it about its foot at the tray's top).
        let body: Entity
        /// Wheel spinners (turn about +z): front left, front right, then the rear pair on one axle.
        let spinners: [Entity]
        /// The front wheels' steering pivots (turn about +y).
        let pivots: [Entity]
        /// The steering wheel (turn about its own +x, after `steeringTilt`), absent where it can't be seen.
        let steeringWheel: Entity?
        /// The toaster's slice of toast (pops up on a boost), the whisk fan (spins with speed).
        let toast: Entity?
        let fan: Entity?
        /// The top of the body (where syrup lands).
        let top: Float
    }

    /// How big the karts draw: each is built at the sizes in this file and drawn this much smaller, so it reads as
    /// a little toy on the giant kitchen's worktop. The world scales the whole kart (and its flames, sparks and
    /// syrup with it) by this; the physics doesn't change.
    static let displayScale: Float = 0.8

    /// The body's foot: the tray's top.
    static let bodyBase: Float = 4.2
    /// Where the boost flames start (the exhaust tips), in the model's frame.
    static let exhausts: [SIMD3<Float>] = [[-15.0, 6.4, -5.8], [-15.0, 6.4, 5.8]]
    /// The driver peg's scale (chunkier than the first karts' drivers) and how far the helmet's middle sits above
    /// the roof: the helmet (radius 2.5) and the shoulders show over every body.
    static let driverScale: Float = 1.15
    static let helmetClearance: Float = 3.4
    /// The driver's hips for a body whose roof is at `top`: the helmet's middle is 7 x `driverScale` above them.
    static func hip(forTop top: Float) -> Float { top + helmetClearance - 7 * driverScale }
    /// How far out the rear wheels sit (built size): where the drift sparks and skid marks start.
    static let rearTrack: Float = 7.9
    /// The steering column's tilt (its ring faces up and back toward the driver).
    static let steeringTilt = simd_quatf(angle: -0.75, axis: [0, 0, 1])
    /// The toast's resting height and how far it pops up.
    static let toastRest: Float = 18.3
    static let toastPop: Float = 3.4

    private static var prototypes: [String: Entity] = [:]

    /// A kart of `build` painted in palette colour `colorIndex`: built the first time, cloned after.
    static func make(build: KartBuild, colorIndex: Int) -> Rig {
        let key = "\(build.code)-\(PlayerTint.wrappedIndex(colorIndex))-\(KitchenMaterial.quality.rawValue)-\(GraphicsSettings.tier.rawValue)"
        let proto: Entity
        if let hit = prototypes[key] {
            proto = hit
        } else {
            proto = buildModel(build: build, colorIndex: colorIndex)
            prototypes[key] = proto
        }
        let model = proto.clone(recursive: true)
        func find(_ name: String) -> Entity? { Self.find(name, in: model) }
        let spinners = ["spinFL", "spinFR", "spinRear"].compactMap(find)
        let pivots = ["pivotFL", "pivotFR"].compactMap(find)
        return Rig(model: model, body: find("kartBody") ?? model, spinners: spinners, pivots: pivots,
                   steeringWheel: find("steeringWheel"), toast: find("toast"), fan: find("fan"),
                   top: topHeight(build.body))
    }

    /// Depth-first search by name (done once per kart, never per frame).
    private static func find(_ name: String, in entity: Entity) -> Entity? {
        if entity.name == name { return entity }
        for child in entity.children {
            if let hit = find(name, in: child) { return hit }
        }
        return nil
    }

    // MARK: Building

    /// The cached materials one kart uses.
    @MainActor
    private struct Paints {
        let paint: any RealityKit.Material
        let deep: any RealityKit.Material
        let rubber: any RealityKit.Material
        let steel: any RealityKit.Material
        let brushed: any RealityKit.Material
        let ceramic: any RealityKit.Material
        let chalk: any RealityKit.Material
        let skin: any RealityKit.Material

        init(colorIndex: Int) {
            paint = KitchenMaterial.toyPaint(player: colorIndex)
            deep = KitchenMaterial.toyPaintDeep(player: colorIndex)
            rubber = KitchenMaterial.rubber
            steel = KitchenMaterial.steel
            brushed = KitchenMaterial.steelBrushed
            ceramic = KitchenMaterial.ceramic()
            chalk = KitchenMaterial.enamel(tint: KitchenPalette.chalk)
            skin = KitchenMaterial.toyPaint(KitchenPalette.skin)
        }
    }

    private static func buildModel(build: KartBuild, colorIndex: Int) -> Entity {
        let m = Paints(colorIndex: colorIndex)
        let castsShadows = GraphicsSettings.profile.castsKeyShadows
        let model = Entity()
        model.name = "kart"

        // Chassis.
        var chassis = RaceBatch()
        addChassis(&chassis, m)
        if build.topping == 3 { addPotLid(&chassis, m) }
        model.addChild(chassis.entity(name: "chassis", shadows: castsShadows))
        addMark(colorIndex: colorIndex, to: model, m)

        // Wheels: the front pair on steering pivots, the rear pair on one axle.
        for (name, pivotName, z) in [("spinFL", "pivotFL", Float(-7.6)), ("spinFR", "pivotFR", Float(7.6))] {
            let pivot = Entity()
            pivot.name = pivotName
            pivot.position = [8.5, 4, z]
            let spinner = Entity()
            spinner.name = name
            wheelBatch(build.wheels, side: z < 0 ? -1 : 1, width: 2.3, at: .zero, m).add(to: spinner)
            KitchenProps.castsShadows(spinner, castsShadows)
            pivot.addChild(spinner)
            model.addChild(pivot)
        }
        let rear = Entity()
        rear.name = "spinRear"
        rear.position = [-8.5, 4, 0]
        var rearWheels = RaceBatch()
        for z in [-rearTrack, rearTrack] {
            rearWheels.merge(wheelBatch(build.wheels, side: z < 0 ? -1 : 1, width: 2.8, at: [0, 0, z], m))
        }
        rearWheels.add(to: rear)
        KitchenProps.castsShadows(rear, castsShadows)
        model.addChild(rear)

        // The sprung body, its foot at the tray's top.
        let body = Entity()
        body.name = "kartBody"
        body.position = [0, bodyBase, 0]
        var shell = RaceBatch()
        let spot = addBody(build.body, &shell, m, model: body)
        if spot.driver { addDriver(&shell, cx: spot.cx, hip: spot.hip, arms: spot.wheel, m) }
        addTopping(build.topping, &shell, bonnet: spot.bonnet, rear: spot.rear, m, body: body)
        shell.add(to: body)
        if spot.wheel {
            addSteeringWheel(to: body, at: [spot.cx + 4.6 * driverScale, spot.hip + 4.9 * driverScale, 0], m)
        }
        KitchenProps.castsShadows(body, castsShadows)
        model.addChild(body)
        return model
    }

    /// A place in the body's frame from kart coordinates (the body's foot is at the tray's top).
    private static func at(_ x: Float, _ y: Float, _ z: Float = 0, turn: simd_quatf? = nil,
                           scale: SIMD3<Float> = [1, 1, 1]) -> RaceGeometry.Place {
        RaceGeometry.Place(at: [x, y - bodyBase, z], turn: turn ?? simd_quatf(angle: 0, axis: [0, 1, 0]), scale: scale)
    }

    /// A place in the model's own frame.
    private static func put(_ x: Float, _ y: Float, _ z: Float = 0, turn: simd_quatf? = nil,
                            scale: SIMD3<Float> = [1, 1, 1]) -> RaceGeometry.Place {
        RaceGeometry.Place(at: [x, y, z], turn: turn ?? simd_quatf(angle: 0, axis: [0, 1, 0]), scale: scale)
    }

    /// A cylinder's axis turned from +y to +z (across the kart), for wheels and axles.
    private static let acrossKart = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
    /// A cylinder's axis turned from +y to +x (along the kart).
    private static let alongKart = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])

    // MARK: Chassis

    private static func addChassis(_ b: inout RaceBatch, _ m: Paints) {
        b.add("deep", m.deep) {
            // The tray, 25 x 10, 2.4 off the ground.
            $0.box([25, 1.8, 10], corner: 0.8, place: put(0, 3.3))
            // The rear panel that carries the mark plate, square to the chase camera.
            $0.box([1.4, 5.2, 8], corner: 0.6, place: put(-13.0, 7.4))
        }
        b.add("steel", m.steel) {
            for x in [Float(-8.5), 8.5] {
                $0.cylinder(radius: 0.5, height: 14.4, segments: 10, caps: false, place: put(x, 4, 0, turn: acrossKart))
            }
            for z in [Float(-5.8), 5.8] {
                $0.cylinder(radius: 0.95, height: 3.2, segments: 12, place: put(-13.4, 6.4, z, turn: alongKart))
            }
        }
        b.add("rubber", m.rubber) {
            // Rubber bumpers front and back, a little narrower than the wheels.
            $0.box([2.6, 2.4, 13], corner: 1.1, place: put(13.4, 4.4))
            $0.box([2.4, 2.4, 12], corner: 1.0, place: put(-13.4, 4.4))
            // The exhausts' dark mouths.
            for z in [Float(-5.8), 5.8] {
                $0.cylinder(radius: 0.6, height: 0.2, segments: 10, place: put(-15.02, 6.4, z, turn: alongKart))
            }
        }
        b.add("chalk", m.chalk) {
            $0.cylinder(radius: 2.4, height: 0.5, segments: 20, place: put(-13.95, 7.6, 0, turn: alongKart))
        }
    }

    /// The driver's shape mark in their deep colour on the cream plate at the back.
    private static func addMark(colorIndex: Int, to model: Entity, _ m: Paints) {
        let symbol = PlayerTint.markSymbol(forIndex: colorIndex)
        guard let texture = KitchenTextures.markDecal(symbol: symbol) else { return }
        let size: Float = 3.6
        let decal = ModelEntity(mesh: .generatePlane(width: size, height: size),
                                materials: [KitchenMaterial.unlitTexture(texture, tint: PlayerTint(buttonIndex: colorIndex).hex,
                                                                         key: symbol)])
        decal.name = "mark"
        // The plane faces +z with the image's top at +y; turned to face back (-x) its right lands on +z, the chase
        // camera's right, so the mark is never mirrored.
        decal.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
        decal.position = [-14.3, 7.6, 0]
        decal.components.set(DynamicLightShadowComponent(castsShadow: false))
        model.addChild(decal)
    }

    private static func addPotLid(_ b: inout RaceBatch, _ m: Paints) {
        // Pot Lid: a round lid strapped to the front as a bumper, knob forward.
        b.add("brushed", m.brushed) {
            $0.cylinder(radius: 7, height: 1.2, segments: 24, place: put(14.9, 7.4, 0, turn: alongKart))
            $0.cylinder(radius: 6.2, height: 0.4, segments: 24, place: put(15.6, 7.4, 0, turn: alongKart))
        }
        b.add("woodDark", KitchenMaterial.wood(.dark)) {
            $0.sphere(radius: 1.5, segments: 12, rings: 8, place: put(16.4, 7.4, 0, scale: [0.8, 1, 1]))
        }
    }

    // MARK: Wheels

    /// One wheel of kind `kind` centred at `at`, its outer face toward `side` (-1 left, +1 right), `width` wide.
    private static func wheelBatch(_ kind: Int, side s: Float, width w: Float, at c: SIMD3<Float>, _ m: Paints) -> RaceBatch {
        var b = RaceBatch()
        let face = s * w / 2   // the outer face's z
        func p(_ x: Float, _ y: Float, _ z: Float, turn: simd_quatf? = nil, scale: SIMD3<Float> = [1, 1, 1]) -> RaceGeometry.Place {
            RaceGeometry.Place(at: c + [x, y, z], turn: turn ?? simd_quatf(angle: 0, axis: [0, 1, 0]), scale: scale)
        }
        /// A rounded rubber tyre 4 in radius (a ring round a core), with six soft nubs round it so its turning
        /// shows; the hub on its outer face carries the detail.
        func tyre(_ g: inout RaceGeometry) {
            let minor: Float = 1.3
            g.torus(major: 4 - minor, minor: minor, segments: 22, sides: 10, place: p(0, 0, 0, scale: [1, 1, w / (2 * minor)]))
            g.cylinder(radius: 4 - minor, height: w * 0.8, segments: 16, place: p(0, 0, 0, turn: acrossKart))
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi
                g.sphere(radius: 0.7, segments: 8, rings: 5, place: p(cos(a) * 3.65, sin(a) * 3.65, 0,
                                                                      scale: [1, 1, w * 0.5]))
            }
        }
        switch kind {
        case 1:   // Cookies: a rubber tyre round a cookie hub with chocolate chips.
            b.add("rubber", m.rubber) { tyre(&$0) }
            b.add("cookie", KitchenMaterial.matteFood(KitchenPalette.cookie)) {
                $0.cylinder(radius: 3.3, height: 1.0, segments: 18, place: p(0, 0, face + s * 0.2, turn: acrossKart))
            }
            b.add("chocolate", KitchenMaterial.matteFood(KitchenPalette.chocolate)) {
                for (x, y) in [(1.4, 1.0), (-1.2, 1.6), (0.2, -1.7), (-1.7, -0.6)] as [(Float, Float)] {
                    $0.box([0.95, 0.95, 0.5], corner: 0.2, segments: 1, place: p(x, y, face + s * 0.8))
                }
            }
        case 2:   // Meatballs: the meatball is the tyre, herbs on it, a cream cap in the middle.
            b.add("meat", KitchenMaterial.matteFood(HexColor(0x7A4630))) {
                $0.sphere(radius: 4, segments: 18, rings: 12, place: p(0, 0, 0, scale: [1, 1, 0.52]))
            }
            b.add("herb", KitchenMaterial.matteFood(KitchenPalette.leaf)) {
                for k in 0..<3 {
                    let a = Float(k) * 2.1 + 0.4
                    $0.box([1.4, 0.5, 0.7], corner: 0.2, segments: 1,
                           place: p(cos(a) * 2.6, sin(a) * 2.6, s * 1.7, turn: simd_quatf(angle: a, axis: [0, 0, 1])))
                }
            }
            b.add("ceramic", m.ceramic) {
                $0.cylinder(radius: 1.3, height: 0.6, segments: 14, place: p(0, 0, s * 2.1, turn: acrossKart))
            }
        case 3:   // Donuts: a baked ring with pink icing and sprinkles on its outer face, a steel hub in the hole.
            b.add("crust", KitchenMaterial.matteFood(KitchenPalette.crust)) {
                $0.torus(major: 2.65, minor: 1.35, segments: 20, sides: 10, place: p(0, 0, 0))
            }
            b.add("icing", KitchenMaterial.glazedFood(KitchenPalette.glazes[2])) {
                $0.torus(major: 2.65, minor: 1.12, segments: 20, sides: 10, place: p(0, 0, s * 0.42))
            }
            b.add("chalk", m.chalk) {
                for k in 0..<5 {
                    let a = Float(k) * 1.3 + 0.2
                    $0.box([0.9, 0.3, 0.3], corner: 0, place: p(cos(a) * 2.65, sin(a) * 2.65, s * 1.5,
                                                                 turn: simd_quatf(angle: a * 2.3, axis: [0, 0, 1])))
                }
            }
            b.add("steel", m.steel) {
                $0.cylinder(radius: 1.35, height: 1.6, segments: 14, place: p(0, 0, 0, turn: acrossKart))
                $0.box([2.4, 0.5, 0.4], corner: 0, place: p(0, 0, s * 0.85))
            }
        default:  // Bottle caps: a rubber tyre round a crimped tomato-enamel cap with steel lug nuts.
            b.add("rubber", m.rubber) { tyre(&$0) }
            b.add("cap", KitchenMaterial.enamel(tint: KitchenPalette.tomato)) {
                $0.cylinder(radius: 2.9, height: 0.8, segments: 18, place: p(0, 0, face + s * 0.3, turn: acrossKart))
                for k in 0..<9 {
                    let a = Float(k) / 9 * 2 * .pi
                    $0.box([0.9, 0.7, 0.8], corner: 0, place: p(cos(a) * 3.0, sin(a) * 3.0, face + s * 0.3,
                                                                 turn: simd_quatf(angle: a, axis: [0, 0, 1])))
                }
            }
            b.add("steel", m.steel) {
                $0.cylinder(radius: 0.9, height: 0.5, segments: 12, place: p(0, 0, face + s * 0.8, turn: acrossKart))
                for k in 0..<3 {
                    let a = Float(k) / 3 * 2 * .pi
                    $0.sphere(radius: 0.45, segments: 8, rings: 5, place: p(cos(a) * 1.75, sin(a) * 1.75, face + s * 0.75))
                }
            }
        }
        return b
    }

    // MARK: Bodies

    /// Where a body seats its driver and carries its topping (kart coordinates).
    private struct Spot {
        var cx: Float
        var hip: Float
        /// The bonnet (where the cherry sits) and the back (where a spoiler or whisk mounts).
        var bonnet: SIMD3<Float>
        var rear: SIMD3<Float>
        var driver = true
        /// A steering wheel (and hands on it) is drawn.
        var wheel = true
    }

    /// The top of each body (kart coordinates), for syrup landing on it.
    private static func topHeight(_ body: Int) -> Float {
        switch body {
        case 1: return 17.1
        case 2: return 14.7
        case 3: return 12.4
        case 4: return 13.0
        default: return 11.8
        }
    }

    private static func addBody(_ body: Int, _ b: inout RaceBatch, _ m: Paints, model: Entity) -> Spot {
        switch body {
        case 1:
            // Toaster: a tall rounded box under a brushed-steel top, a slice of toast in the front slot and the
            // driver popping out of the back one; a lever and a dial on the side, a steel trim round its foot.
            b.add("paint", m.paint) { $0.box([22, 12.5, 13], corner: 3.6, place: at(0.4, 10.45)) }
            b.add("brushed", m.brushed) {
                $0.box([18.5, 0.7, 10.2], corner: 0.35, place: at(0.4, 16.75))
                $0.box([22.6, 1.3, 13.4], corner: 0.6, place: at(0.4, 5.2))
            }
            b.add("rubber", m.rubber) {
                $0.box([7.4, 0.25, 2.6], corner: 0, place: at(5.2, 17.15))
                $0.box([9.6, 0.25, 7.6], corner: 0, place: at(-4.6, 17.15))
            }
            b.add("deep", m.deep) {
                $0.box([2.2, 1.6, 2.4], corner: 0.6, place: at(-7, 12.5, 6.9))
                $0.cylinder(radius: 1.2, height: 0.6, segments: 14, place: at(3, 10, 6.6, turn: acrossKart))
            }
            var toast = RaceBatch()
            toast.add("crust", KitchenMaterial.matteFood(KitchenPalette.crust)) {
                $0.box([6.4, 6.6, 1.8], corner: 1.3, place: RaceGeometry.Place())
            }
            let slice = toast.entity(name: "toast")
            slice.position = [5.2, toastRest - bodyBase, 0]
            model.addChild(slice)
            return Spot(cx: -4.6, hip: hip(forTop: 17.1), bonnet: [10.2, 17.1, 0], rear: [-10, 17.1, 0], wheel: false)
        case 2:
            // Teacup: a cup on a cream saucer, tea inside with the driver sitting in it, the handle at the back.
            b.add("ceramic", m.ceramic) {
                $0.lathe([[0, 0], [5, 0], [5.4, 0.3], [7.6, 1.1], [8, 1.5], [7.6, 1.6], [5.4, 0.9], [0, 0.9]],
                         segments: 28, place: at(0, 4.2))
            }
            b.add("paint", m.paint) {
                $0.lathe([[0, 0], [4.6, 0], [5.2, 0.6], [6.8, 5], [7.6, 9.4], [7.6, 9.6], [7.0, 9.6], [7.0, 9.4],
                          [6.2, 5], [4.6, 1.4], [0, 1.4]], segments: 28, place: at(0, 5.1))
                $0.torus(major: 2.7, minor: 0.85, sweep: 220 * .pi / 180, segments: 14, sides: 8,
                         place: at(-7.7, 10.6, 0, turn: simd_quatf(angle: .pi, axis: [0, 1, 0])))
            }
            b.add("tea", KitchenMaterial.glazedFood(KitchenPalette.syrup)) {
                $0.cylinder(radius: 6.4, height: 0.3, segments: 24, place: at(0, 12.7))
            }
            return Spot(cx: -0.6, hip: hip(forTop: 14.7), bonnet: [6.9, 14.7, 0], rear: [-7.5, 14.7, 0])
        case 3:
            // Gravy Boat: a long oval boat on a foot, gravy inside, a spout at the front and a curled handle at
            // the back.
            b.add("ceramic", m.ceramic) { $0.cylinder(radius: 4.2, height: 1.6, segments: 20, place: at(0, 5.0)) }
            b.add("paint", m.paint) {
                $0.lathe([[0, 0], [4.5, 0], [6.4, 1.4], [7.5, 3.8], [8, 6.4], [7.6, 6.6], [7.1, 4.0], [6.0, 1.9],
                          [4, 0.9], [0, 0.9]], segments: 28, place: at(0, 5.8, scale: [1.6, 1, 0.85]))
                $0.cone(radius: 3.0, height: 7.5, segments: 16,
                        place: at(13.6, 11.8, 0, turn: simd_quatf(angle: -.pi / 2.6, axis: [0, 0, 1])))
            }
            b.add("deep", m.deep) {
                // The handle's loop faces the chase camera, so the boat reads from behind by its "O". It stands
                // just off the boat's rim (12.8 back) and above the mark plate (whose top is at 10).
                $0.torus(major: 2.3, minor: 0.85, segments: 18, sides: 8,
                         place: at(-13.6, 13.2, 0, turn: simd_quatf(angle: .pi / 2, axis: [0, 1, 0])))
            }
            b.add("gravy", KitchenMaterial.glazedFood(KitchenPalette.chocolate.mixed(with: KitchenPalette.syrup, amount: 0.5))) {
                $0.cylinder(radius: 7.2, height: 0.3, segments: 24, place: at(0, 11.2, scale: [1.6, 1, 0.85]))
            }
            return Spot(cx: -2.4, hip: hip(forTop: 12.4), bonnet: [7.5, 12.4, 0], rear: [-11.5, 12.4, 0])
        case 4:
            // Butter Dish: a cream plate, the domed lid in the driver's colour over the front, and the driver on
            // a pat of butter behind it with a deep-colour backrest.
            b.add("ceramic", m.ceramic) {
                $0.box([24.5, 2.2, 11.6], corner: 1.0, place: at(0, 5.3))
                $0.sphere(radius: 1.8, segments: 14, rings: 8, place: at(5.2, 13.7))
            }
            b.add("butter", KitchenMaterial.glazedFood(KitchenPalette.butter)) {
                $0.box([7.2, 2.6, 7.6], corner: 1.0, place: at(-4.4, 7.7))
            }
            b.add("paint", m.paint) { $0.box([12.5, 6.6, 11.0], corner: 3.2, place: at(5.2, 9.7)) }
            b.add("deep", m.deep) {
                $0.box([12.9, 1.0, 11.4], corner: 0.5, place: at(5.2, 6.9))
                // A low, rounded backrest: the driver's helmet stays clear over it.
                $0.box([2.2, 4.2, 8.2], corner: 1.0, place: at(-8.8, 10.6))
            }
            return Spot(cx: -4.4, hip: hip(forTop: 13.0), bonnet: [9.8, 12.6, 0], rear: [-10.2, 12.6, 0])
        default:
            // Lunchbox: a chunky box with a deep-colour lid seam, a steel latch, the driver sitting in its open
            // top and the carry handle behind them like a roll bar.
            b.add("paint", m.paint) { $0.box([22, 7.6, 13], corner: 3.2, place: at(0.6, 8.0)) }
            b.add("deep", m.deep) { $0.box([22.4, 1.2, 13.4], corner: 0.6, place: at(0.6, 9.6)) }
            b.add("rubber", m.rubber) {
                $0.box([9.5, 0.3, 9], corner: 0, place: at(-2.6, 11.85))
                // The carry handle, folded back flat on the lid behind the driver (a low arch, not a roll bar).
                let tilt = simd_quatf(angle: 0.95, axis: [0, 0, 1])
                let arch: [SIMD3<Float>] = (0...10).map { j in
                    let a = Float(j) / 10 * .pi
                    return tilt.act(SIMD3<Float>(0, sin(a) * 3.2, -cos(a) * 4.4)) + [-8.0, 11.8 - bodyBase, 0]
                }
                $0.tube(arch, radius: 0.8, sides: 10, reference: [1, 0, 0])
            }
            b.add("steel", m.steel) {
                $0.box([1.0, 2.8, 3.2], corner: 0.3, segments: 2, place: at(11.75, 9.6))
                for z in [Float(-4.4), 4.4] {
                    $0.sphere(radius: 0.9, segments: 10, rings: 6, place: at(-8.0, 11.9, z))
                }
            }
            return Spot(cx: -2.6, hip: hip(forTop: 11.8), bonnet: [7.2, 11.8, 0], rear: [-11, 11.8, 0])
        }
    }

    // MARK: Driver

    /// A chunky peg driver seated at `cx` with hips at `hip` (`driverScale` times the first drivers' size): a
    /// deep-colour suit and round shoulders, a skin-tone head under a cream helmet with a broad stripe of the
    /// driver's colour over the crown and down the back (what the chase camera sees of every kart ahead), and arms
    /// reaching to the wheel when `arms`. About 10.5 tall; the shoulders and helmet show over every body.
    private static func addDriver(_ b: inout RaceBatch, cx: Float, hip: Float, arms: Bool, _ m: Paints) {
        let k = driverScale
        b.add("deep", m.deep) {
            $0.cylinder(radius: 2.3 * k, height: 4.4 * k, segments: 16, place: at(cx, hip + 2.2 * k))
            $0.sphere(radius: 2.3 * k, segments: 16, rings: 8, place: at(cx, hip + 4.4 * k, scale: [1, 0.7, 1.15]))
            if arms {
                for z in [Float(-1), 1] {
                    let path: [SIMD3<Float>] = [[cx + 0.3 * k, hip + 4.3 * k - bodyBase, z * 2.4 * k],
                                                [cx + 2.6 * k, hip + 3.4 * k - bodyBase, z * 2.3 * k],
                                                [cx + 4.0 * k, hip + 4.6 * k - bodyBase, z * 1.4 * k]]
                    $0.tube(path, radius: 0.75 * k, sides: 8, reference: [0, 1, 0])
                }
            }
        }
        b.add("skin", m.skin) { $0.sphere(radius: 1.9 * k, segments: 14, rings: 10, place: at(cx + 0.35 * k, hip + 6.6 * k)) }
        let helmet = hip + 7.0 * k, r = 2.15 * k
        b.add("chalk", m.chalk) {
            $0.sphere(radius: r, segments: 18, rings: 12, place: at(cx - 0.25 * k, helmet, scale: [1, 0.92, 1]))
        }
        b.add("paint", m.paint) {
            // The stripe: a band over the crown from the brow to the nape, so it shows from behind too.
            let band: [SIMD3<Float>] = (0...8).map { j in
                let a = Float(j) / 8 * 1.9 * .pi / 2 - 0.25
                return SIMD3<Float>(cx - 0.25 * k + cos(a + .pi / 2) * (r + 0.05), helmet - bodyBase + sin(a + .pi / 2) * (r * 0.92 + 0.05), 0)
            }
            $0.tube(band, radius: 0.55 * k, sides: 8, reference: [0, 0, 1], place: RaceGeometry.Place(scale: [1, 1, 1.6]))
        }
    }

    /// The steering wheel on its column, as its own entity so it can turn with the front wheels.
    private static func addSteeringWheel(to body: Entity, at position: SIMD3<Float>, _ m: Paints) {
        var b = RaceBatch()
        // Built with its ring facing +x (the column's axis); the entity is tilted by `steeringTilt`.
        let facingX = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        b.add("rubber", m.rubber) {
            $0.torus(major: 1.9, minor: 0.42, segments: 18, sides: 8, place: RaceGeometry.Place(turn: facingX))
        }
        b.add("steel", m.steel) {
            $0.box([0.4, 3.6, 0.5], corner: 0, place: RaceGeometry.Place())
            $0.sphere(radius: 0.6, segments: 10, rings: 6, place: RaceGeometry.Place())
            $0.cylinder(radius: 0.35, height: 3.5, segments: 8, caps: false,
                        place: RaceGeometry.Place(at: [1.75, 0, 0], turn: alongKart))
        }
        let wheel = b.entity(name: "steeringWheel")
        wheel.position = position - [0, bodyBase, 0]
        wheel.orientation = steeringTilt
        body.addChild(wheel)
    }

    // MARK: Toppings

    private static func addTopping(_ topping: Int, _ b: inout RaceBatch, bonnet: SIMD3<Float>, rear: SIMD3<Float>,
                                   _ m: Paints, body: Entity) {
        switch topping {
        case 1:   // Spoon Spoiler: a spoon laid across the back on two short struts, like a wing, bowl to one side.
            // Low (its top about 1.6 over the roof, under the helmet) and narrower than the wheels.
            b.add("steel", m.steel) {
                for z in [Float(-3.2), 3.2] {
                    $0.box([0.8, 1.6, 0.8], corner: 0.3, segments: 2, place: at(rear.x - 0.4, rear.y + 0.5, z))
                }
                $0.cylinder(radius: 0.5, height: 9.4, segments: 12, place: at(rear.x - 0.6, rear.y + 1.4, -1.4, turn: acrossKart))
                $0.sphere(radius: 1, segments: 18, rings: 10, place: at(rear.x - 0.6, rear.y + 1.4, 5.0, scale: [2.2, 0.8, 2.5]))
                $0.sphere(radius: 0.7, segments: 10, rings: 6, place: at(rear.x - 0.6, rear.y + 1.4, -6.1))
            }
        case 2:   // Whisk Fan: a wooden handle lying back, the whisk's wire loops spinning on it like a fan.
            b.add("woodDark", KitchenMaterial.wood(.dark)) {
                $0.cylinder(radius: 0.9, height: 6, segments: 10,
                            place: at(rear.x + 0.5, rear.y + 0.4, 0, turn: simd_quatf(angle: .pi / 2.4, axis: [0, 0, 1])))
            }
            var fan = RaceBatch()
            fan.add("steel", m.steel) {
                for k in 0..<3 {
                    let phi = Float(k) / 3 * .pi
                    let across = SIMD3<Float>(0, cos(phi), sin(phi))
                    let loop: [SIMD3<Float>] = (0...20).map { j in
                        let t = Float(j) / 20 * 2 * .pi
                        return SIMD3<Float>(-3.6 * (1 - cos(t)), 0, 0) + across * (2.5 * sin(t))
                    }
                    $0.tube(loop, radius: 0.28, sides: 6, reference: [1, 0, 0])
                }
                $0.sphere(radius: 0.7, segments: 8, rings: 5, place: RaceGeometry.Place())
            }
            let whisk = fan.entity(name: "fan")
            // Low behind the driver: the loops (2.1 across) stay under the helmet from the chase camera.
            whisk.scale = [0.85, 0.85, 0.85]
            whisk.position = [rear.x - 2.4, rear.y + 1.0 - bodyBase, 0]
            body.addChild(whisk)
        case 3:
            break   // Pot Lid is a front bumper (on the chassis).
        default:  // Cherry on the bonnet.
            b.add("cherry", KitchenMaterial.glazedFood(KitchenPalette.tomato)) {
                $0.sphere(radius: 2.1, segments: 16, rings: 10, place: at(bonnet.x, bonnet.y + 1.8))
            }
            b.add("leaf", KitchenMaterial.matteFood(KitchenPalette.leaf)) {
                $0.box([0.5, 2.6, 0.5], corner: 0, place: at(bonnet.x + 0.4, bonnet.y + 4.3, 0,
                                                              turn: simd_quatf(angle: -0.4, axis: [0, 0, 1])))
            }
        }
    }
}

extension RaceBatch {
    /// Adds every part of `other` (keeping this batch's material where both have the same key).
    mutating func merge(_ other: RaceBatch) {
        other.forEachPart { key, material, geometry in
            add(key, material) { $0.append(geometry) }
        }
    }
}
#endif
