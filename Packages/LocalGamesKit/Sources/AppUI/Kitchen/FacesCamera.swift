#if os(iOS)
import RealityKit
import RealtimeKit

/// Marks an entity that turns to face the scene's camera every frame (badges, name tags, puffs, flashes, the ball's
/// halo): its +Z points at the camera and its +Y stays up on screen. Use `entity.facesCamera()`.
///
/// This replaces RealityKit's `BillboardComponent`, which crashed the app (EXC_BAD_ACCESS inside CoreRE's
/// `BillboardManagerStateTracking::buildPerEntityStateForDirtyEntityHierarchies`) when billboarded entities were
/// toggled, re-parented or torn down with their scene. `FacesCameraSystem` keeps no references between frames and
/// only touches entities that are active (enabled and in the scene) that frame.
public struct FacesCameraComponent: Component {
    public init() {}
}

/// Turns every active `FacesCameraComponent` entity toward the scene's active perspective camera, once a frame.
/// Registered once, the first time an entity is marked.
public struct FacesCameraSystem: System {
    private static let facers = EntityQuery(where: .has(FacesCameraComponent.self))
    private static let cameras = EntityQuery(where: .has(PerspectiveCameraComponent.self))

    public init(scene: RealityKit.Scene) {}

    public func update(context: SceneUpdateContext) {
        let facers = context.entities(matching: Self.facers, updatingSystemWhen: .rendering)
        // The camera: the scenes here each add one `PerspectiveCamera` (with `content.camera = .virtual`).
        var eye: SIMD3<Float>?
        var up = SIMD3<Float>(0, 1, 0)
        for camera in context.entities(matching: Self.cameras, updatingSystemWhen: .rendering) where camera.isActive {
            let m = camera.transformMatrix(relativeTo: nil)
            eye = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            up = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
            break
        }
        guard let eye else { return }
        for entity in facers where entity.isActive && entity.parent != nil {
            guard let q = Facing.rotation(at: entity.position(relativeTo: nil), eye: eye, up: up) else { continue }
            entity.setOrientation(simd_quatf(ix: q.x, iy: q.y, iz: q.z, r: q.w), relativeTo: nil)
        }
    }
}

public extension Entity {
    /// Makes this entity face the camera every frame (see `FacesCameraComponent`). Use instead of
    /// `BillboardComponent`, which is not safe here.
    func facesCamera() {
        FacesCameraRegistration.once()
        components.set(FacesCameraComponent())
    }
}

@MainActor
private enum FacesCameraRegistration {
    private static var done = false
    static func once() {
        guard !done else { return }
        done = true
        FacesCameraComponent.registerComponent()
        FacesCameraSystem.registerSystem()
    }
}
#endif
