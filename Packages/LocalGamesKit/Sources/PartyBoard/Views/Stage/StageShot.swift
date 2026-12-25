#if os(iOS)
import GameCore
import RealityKit
import RealtimeKit
import simd
import AppUI

/// A still of a map with people on it, for looking at the new board before its rules are in: whoever's turn it is stands at
/// a fork, everyone else further round. Test builds show it (`StageShotView`); the match will use the same stage.
@MainActor
enum StageShot: String {
    /// Behind the player at the fork.
    case turn
    /// The whole map.
    case map

    /// The people's scale: bigger than life beside the spaces, so faces read on a phone.
    static let personScale: Float = 1.85

    static func requests(_ players: [PlayerInfo]) -> [ToyFigureLook.Request] {
        players.map { ToyFigureLook.Request(palette: BoardPiece3D.palette($0), outfit: BoardPiece3D.outfit, scale: personScale, look: $0.displayLook) }
    }

    /// The camera: where it stands, what it looks at and its vertical field of view, for a view `aspect` wide to tall.
    func camera(aspect: Float) -> (eye: SIMD3<Float>, target: SIMD3<Float>, fov: Float) {
        // Framed for a tall phone; a wider view (an iPad) needs less height for the same width.
        let phone: Float = 0.46
        switch self {
        case .turn:
            return ([79, 51, 42], [8, 6, -22], 48)
        case .map:
            let width = 2 * atan(tan(46 / 2 * Float.pi / 180) * phone / min(max(aspect, phone), 0.8))
            return ([0, 188, 196], [0, 3, 4], max(width * 180 / .pi, 30))
        }
    }

    func build(_ players: [PlayerInfo], aspect: Float) -> Entity {
        let root = Entity()
        let stage = MapStage(.counter)
        let shot = camera(aspect: aspect)
        let yaw = atan2(shot.eye.x - shot.target.x, shot.eye.z - shot.target.z)
        KitchenLighting.install(on: root, unit: 1, focus: [0, 0, -6], span: 230, cameraYaw: self == .map ? 0 : yaw - 0.9)
        root.addChild(KitchenProps.skyDome(radius: 2400))
        root.addChild(stage.root)

        // Whoever is first is at the fork by the sink; the rest are on the bridge, behind the tap and at the duel.
        let spaces = [9, 24, 13, 7, 28, 19]
        for (player, space) in zip(players, spaces) {
            let person = ToyFigureLook.figure(palette: BoardPiece3D.palette(player), outfit: BoardPiece3D.outfit,
                                              scale: Self.personScale, look: player.displayLook)
            person.position = stage.footing(space)
            // Figures face +x: turn them to the camera, a little to one side.
            person.orientation = simd_quatf(angle: yaw - .pi / 2 + (space == 9 ? -0.25 : 0.35), axis: [0, 1, 0])
            var pose = ToyFigure.standing
            pose.head.rotation = pose.head.rotation * Quat(angle: 0.3, axis: [0, 0, 1])
            ToyFigureRig(person).apply(pose)
            let shadow = KitchenProps.contactShadow(radius: 3.6)
            shadow.position = stage.footing(space) + [0, 0.06, 0]
            root.addChild(shadow)
            root.addChild(person)
        }
        if self == .turn, let mover = players.first {
            let fork = stage.map[9], here = SIMD3<Float>(fork.position)
            let ring = MapProps.ring(radius: 5, colour: PlayerTint(index: mover.colorIndex).hex)
            ring.position = here + [0, 0.3, 0]
            root.addChild(ring)
            for exit in fork.exits {
                let way = SIMD3<Float>(stage.map[exit.to].position) - here
                let direction = simd_normalize(SIMD3<Float>(way.x, 0, way.z))
                let arrow = MapProps.arrow(colour: KitchenPalette.butter)
                arrow.position = here + direction * 5.8 + [0, 2.6, 0]
                arrow.orientation = simd_quatf(angle: atan2(-direction.z, direction.x), axis: [0, 1, 0])
                root.addChild(arrow)
            }
        }

        let camera = PerspectiveCamera()
        camera.camera.near = 2
        camera.camera.far = 5000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = shot.fov
        camera.look(at: shot.target, from: shot.eye, relativeTo: nil)
        root.addChild(camera)
        return root
    }
}
#endif
