import Foundation
#if canImport(simd)
import simd
#endif

/// Camera-facing ("billboard") maths for flat things in a 3D scene: name badges, puffs, flashes, the ball's halo.
/// Platform-free so it is tested on Linux; AppUI's `FacesCameraSystem` applies it to entities each frame.
public enum Facing {
    /// The world rotation that turns an entity at `position` so its +Z points at the camera at `eye`, with its +Y
    /// as close to `up` as it can be (pass the camera's up, so the thing stands upright on screen). Falls back to
    /// `fallbackUp` when `up` is (nearly) along the line of sight, and returns nil when there is no line of sight
    /// (the entity sits on the camera) or no usable up at all.
    public static func rotation(at position: SIMD3<Float>, eye: SIMD3<Float>, up: SIMD3<Float>,
                                fallbackUp: SIMD3<Float> = [0, 1, 0]) -> Quat? {
        let toEye = eye - position
        let distance = simd_length(toEye)
        guard distance > 1e-6, distance.isFinite else { return nil }
        let z = toEye / distance
        for candidate in [up, fallbackUp, [0, 0, 1]] as [SIMD3<Float>] {
            let side = simd_cross(candidate, z)
            let length = simd_length(side)
            guard length > 1e-3, length.isFinite else { continue }
            let x = side / length
            let y = simd_cross(z, x)
            return Quat(columns: x, y, z)
        }
        return nil
    }
}
