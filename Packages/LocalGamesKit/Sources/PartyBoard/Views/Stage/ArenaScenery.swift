#if os(iOS)
import RealityKit
import simd
import AppUI

/// Where each minigame is played: a real thing on the counter, 100 units across with its floor at y = 0, and the kitchen
/// round it.
@MainActor
enum ArenaScenery {
    typealias Place = KitchenGeometry.Place

    /// Half the arena, scene units.
    static let half: Float = 50
    /// Noodle Tug: the soup between the teams.
    static let soupRadius: Float = 11

    static func build(_ kind: MinigameKind) -> Entity {
        let root = Entity()
        root.name = "arena-\(kind.rawValue)"
        // How far the counter is below the arena's floor.
        let counter: Float
        switch kind {
        case .crumbGrab:
            counter = -3.2
            root.addChild(plate())
            root.addChild(cloth(y: counter + 0.1))
        case .plateShove:
            counter = -10
            root.addChild(pan())
            root.addChild(hob(y: counter))
        case .peaDodge:
            counter = -4
            root.addChild(board([106, 106]))
        case .noodleTug:
            counter = -4
            root.addChild(board([46, 150]))
            root.addChild(soup())
            root.addChild(cloth(y: counter + 0.1))
        case .cakeClimb:
            counter = -12
            root.addChild(CakeScenery.build())
        case .lapDash:
            counter = -2.4
            root.addChild(RoundScenery.tray())
            root.addChild(cloth(y: counter + 0.1))
        case .icingSplat:
            counter = -4.4
            root.addChild(RoundScenery.biscuit())
        case .kickOff:
            counter = -4
            root.addChild(board([90, 124]))
            root.addChild(RoundScenery.pitch())
        case .rollingPin:
            counter = -5.6
            root.addChild(RoundScenery.dough())
            let under = board([96, 126])
            under.position.y = -1.6
            root.addChild(under)
        }
        let room = KitchenRoom.build(around: kind == .cakeClimb ? [90, 230] : kind == .lapDash || kind == .kickOff || kind == .rollingPin ? [62, 76] : [62, 62], unit: 1, enclosure: .back, counter: kind == .plateShove ? .stone : .butcherBlock, props: true, haze: true, seed: kind.paletteIndex)
        room.position.y = counter
        root.addChild(room)
        root.addChild(dressing(kind, y: counter))
        return root
    }

    /// A dinner plate for giants: a flat well with a painted band and a rim that turns up at the edge.
    private static func plate() -> Entity {
        var b = KitchenBatch()
        b.add("plate", KitchenMaterial.ceramic()) {
            $0.lathe([[0, -3], [30, -3], [32, -3.2], [34, -3], [50, -0.6], [64, 3.2], [66, 4.2], [65.4, 4.7], [63, 4.1], [52, 0.5], [49, 0], [0, 0]],
                     segments: 72)
        }
        b.add("band", KitchenMaterial.enamel(tint: KitchenPalette.glazes[1])) {
            $0.lathe([[56.4, 1.98], [59.6, 3.06], [59.6, 3.16], [56.4, 2.1]], segments: 72)
        }
        return b.entity(name: "plate", shadows: true)
    }

    /// A chopping board, its top at y = 0.
    private static func board(_ size: SIMD2<Float>) -> Entity {
        var b = KitchenBatch()
        let pale = HexColor(0xDDB685)
        b.add("board", KitchenMaterial.toyPaint(pale)) { $0.box([size.x, 4, size.y], corner: 1.6, segments: 5, place: Place(at: [0, -2, 0])) }
        b.add("edge", KitchenMaterial.toyPaint(pale.mixed(with: KitchenPalette.woodDark, amount: 0.45))) {
            for x in [Float(-1), 1] { $0.box([2.4, 4.1, size.y + 0.1], corner: 1.2, place: Place(at: [x * (size.x / 2 - 1.2), -2.01, 0])) }
        }
        b.add("grain", KitchenMaterial.matteFood(pale.mixed(with: KitchenPalette.woodDark, amount: 0.22))) {
            let lines = Int(size.y / 6)
            for k in 0..<lines {
                let z = (Float(k) + 0.5) * size.y / Float(lines) - size.y / 2, inset = Float((k * 7) % 5) * 5 + 6
                $0.box([size.x - inset * 2, 0.06, 0.2], place: Place(at: [Float((k * 3) % 4) * 2 - 3, 0.01, z]))
            }
        }
        return b.entity(name: "board", shadows: true)
    }

    private static func cloth(y: Float) -> Entity {
        let e = KitchenProps.model(KitchenMeshes.floorQuad(min: [-110, -58], max: [110, 190], y: y, uvSize: 14),
                                   KitchenMaterial.gingham(repeats: 1), name: "cloth")
        KitchenProps.castsShadows(e, false)
        return e
    }

    /// The pan, hot all over; `ArenaScene` lays the part that is safe to stand on over it.
    private static func pan() -> Entity {
        var b = KitchenBatch()
        let iron = KitchenPalette.castIron
        b.add("iron", KitchenMaterial.toyPaint(iron)) {
            $0.lathe([[0, -8], [48, -8], [54, -6], [66, 6.4], [67, 7.6], [66, 8.2], [64.4, 7.6], [54, -0.8], [50, -1.6], [0, -1.6]], segments: 72)
        }
        b.add("handle", KitchenMaterial.toyPaint(iron.mixed(with: KitchenPalette.chalk, amount: 0.06))) {
            let turn = simd_quatf(angle: -0.62, axis: [0, 1, 0])
            $0.box([56, 4, 9], corner: 1.8, segments: 5, place: Place(at: turn.act([92, 7.4, 0]), turn: turn))
        }
        // The heat: brightest at the wall.
        let hot = HexColor(0xE8542A), glow = HexColor(0xF6A23C)
        for k in 0..<5 {
            let outer = 52 - Float(k) * 3.6, t = Float(k) / 4
            b.add("heat\(k)", KitchenMaterial.unlit(glow.mixed(with: hot, amount: Double(t)).mixed(with: iron, amount: Double(t) * 0.62))) {
                $0.lathe([[outer, -1.4 + t * 0.2], [0, -1.4 + t * 0.2]], segments: 64)
            }
        }
        return b.entity(name: "pan", shadows: true)
    }

    private static func hob(y: Float) -> Entity {
        var b = KitchenBatch()
        b.add("plate", KitchenMaterial.steelBrushed) { $0.box([190, 2, 150], corner: 1, place: Place(at: [0, y + 1, 6])) }
        b.add("bars", KitchenMaterial.toyPaint(KitchenPalette.castIron)) {
            for x in [Float(-40), 0, 40] { $0.box([4, 2.4, 140], corner: 0.8, place: Place(at: [x, y + 2.4, 6])) }
            for z in [Float(-40), 40] { $0.box([180, 2.4, 4], corner: 0.8, place: Place(at: [0, y + 2.4, z])) }
        }
        return b.entity(name: "hob", shadows: true)
    }

    /// Tomato soup in a bowl let into the board.
    private static func soup() -> Entity {
        var b = KitchenBatch()
        b.add("bowl", KitchenMaterial.ceramic()) {
            $0.lathe([[0, -3], [soupRadius + 2.4, -3], [soupRadius + 3, 1.2], [soupRadius + 2, 1.8], [soupRadius, 1], [soupRadius - 0.6, -0.5]], segments: 48)
        }
        b.add("soup", KitchenMaterial.glazedFood(HexColor(0xD9482B))) {
            $0.lathe([[soupRadius, 0.4], [0, 0.4]], segments: 48)
            $0.sphere(radius: 0.1, place: Place(at: [0, 0.3, 0]))
        }
        b.add("cream", KitchenMaterial.matteFood(KitchenPalette.chalk)) {
            var swirl: [SIMD3<Float>] = []
            for k in 0...30 {
                let t = Float(k) / 30, a = t * 9
                swirl.append([cos(a) * t * 8.6, 0.42, sin(a) * t * 8.6])
            }
            $0.tube(swirl, radius: 0.34, reference: [0, 1, 0])
        }
        return b.entity(name: "soup", shadows: true)
    }

    private static func dressing(_ kind: MinigameKind, y: Float) -> Entity {
        let root = Entity()
        root.name = "dressing"
        func stand(_ e: Entity, _ x: Float, _ z: Float, turn: Float = 0) {
            e.position = [x, y, z]
            e.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
            KitchenProps.castsShadows(e, true)
            root.addChild(e)
        }
        switch kind {
        case .crumbGrab:
            stand(KitchenProps.fork(unit: 4.4), -70, 6, turn: .pi / 2)
            stand(KitchenProps.knife(unit: 4.4), 70, 6, turn: .pi / 2)
            stand(KitchenProps.breadLoaf(unit: 2.2), -52, -78, turn: 0.4)
            stand(KitchenProps.mug(unit: 2.6, tint: KitchenPalette.glazes[3], coffee: true), 62, -74, turn: -0.6)
        case .plateShove:
            stand(KitchenProps.saltShaker(unit: 2.2), -78, -78)
            stand(KitchenProps.kettle(unit: 1.8, tint: KitchenPalette.glazes[0]), 74, -92, turn: 2.4)
        case .peaDodge:
            stand(KitchenProps.bowl(unit: 2.6, tint: KitchenPalette.glazes[2]), -48, -92)
            stand(KitchenProps.cherryTomato(unit: 4), 30, -76)
            stand(KitchenProps.cherryTomato(unit: 3.6), 44, -82, turn: 1)
            stand(KitchenProps.pottedHerb(unit: 1.7), 82, -88)
        case .noodleTug:
            stand(KitchenProps.jar(unit: 1.7, fill: HexColor(0xE8C46A)), -46, -60)
            stand(KitchenProps.pottedHerb(unit: 1.4), 50, -64)
            stand(KitchenProps.cherryTomato(unit: 4.2), 36, -34)
            stand(KitchenProps.cherryTomato(unit: 3.6), 45, -26, turn: 1)
        case .lapDash:
            stand(KitchenProps.mug(unit: 2.6, tint: KitchenPalette.glazes[2], coffee: true), -44, -84, turn: 0.6)
            stand(KitchenProps.rollingPin(unit: 2.4), 30, -82, turn: 0.2)
        case .icingSplat:
            stand(KitchenProps.jar(unit: 1.9, fill: HexColor(0xE86A92)), -56, -76)
            stand(KitchenProps.jar(unit: 1.6, fill: HexColor(0x6FB7D6)), -36, -84)
            stand(KitchenProps.woodenSpoon(unit: 2), 38, -76, turn: 0.5)
        case .rollingPin:
            stand(KitchenProps.jar(unit: 1.9, fill: KitchenPalette.chalk), -50, -86)
            stand(KitchenProps.bowl(unit: 2.6, tint: KitchenPalette.glazes[1]), 38, -88)
        case .kickOff:
            stand(KitchenProps.saltShaker(unit: 2.2), -52, -84)
            stand(KitchenProps.cherryTomato(unit: 4), 40, -86)
            stand(KitchenProps.cherryTomato(unit: 3.6), 52, -80, turn: 1)
        case .cakeClimb: break
        }
        return root
    }
}
#endif
