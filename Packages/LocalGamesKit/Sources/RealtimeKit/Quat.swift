import Foundation
#if canImport(simd)
import simd
#endif

/// A rotation as a unit quaternion (x, y, z, w), so the pose maths runs on Linux too; the scene turns it into a
/// `simd_quatf(ix:iy:iz:r:)`.
public struct Quat: Sendable, Equatable {
    public var x: Float, y: Float, z: Float, w: Float

    public init(x: Float, y: Float, z: Float, w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public static let identity = Quat(x: 0, y: 0, z: 0, w: 1)

    /// `angle` radians about the unit `axis`.
    public init(angle: Float, axis: SIMD3<Float>) {
        let a = simd_normalize(axis), s = sin(angle / 2)
        self.init(x: a.x * s, y: a.y * s, z: a.z * s, w: cos(angle / 2))
    }

    /// The rotation whose columns are `c0`, `c1`, `c2` (orthonormal, right-handed).
    public init(columns c0: SIMD3<Float>, _ c1: SIMD3<Float>, _ c2: SIMD3<Float>) {
        let trace = c0.x + c1.y + c2.z
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            self.init(x: (c1.z - c2.y) / s, y: (c2.x - c0.z) / s, z: (c0.y - c1.x) / s, w: s / 4)
        } else if c0.x > c1.y && c0.x > c2.z {
            let s = (1 + c0.x - c1.y - c2.z).squareRoot() * 2
            self.init(x: s / 4, y: (c1.x + c0.y) / s, z: (c2.x + c0.z) / s, w: (c1.z - c2.y) / s)
        } else if c1.y > c2.z {
            let s = (1 + c1.y - c0.x - c2.z).squareRoot() * 2
            self.init(x: (c1.x + c0.y) / s, y: s / 4, z: (c2.y + c1.z) / s, w: (c2.x - c0.z) / s)
        } else {
            let s = (1 + c2.z - c0.x - c1.y).squareRoot() * 2
            self.init(x: (c2.x + c0.z) / s, y: (c2.y + c1.z) / s, z: s / 4, w: (c0.y - c1.x) / s)
        }
        let n = (x * x + y * y + z * z + w * w).squareRoot()
        x /= n
        y /= n
        z /= n
        w /= n
    }

    public var conjugate: Quat { Quat(x: -x, y: -y, z: -z, w: w) }

    public static func * (a: Quat, b: Quat) -> Quat {
        Quat(x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
             w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)
    }

    /// `v` turned by this rotation.
    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let u = SIMD3(x, y, z)
        let t = 2 * simd_cross(u, v)
        return v + w * t + simd_cross(u, t)
    }
}
