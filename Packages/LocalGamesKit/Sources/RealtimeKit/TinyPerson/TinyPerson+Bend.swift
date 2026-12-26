import Foundation
#if canImport(simd)
import simd
#endif
#if canImport(Accelerate)
import Accelerate
#endif

extension TinyPerson {
    /// A person's body, ready to be bent into a pose every frame by the app itself. RealityKit can bend a skinned mesh, but it
    /// does so on the GPU and the main thread waits there for the answer, every frame, which older phones feel and the
    /// simulator does not survive.
    ///
    /// The vertices are put in order of the two bones they follow, so each stretch of them (a sleeve, a knee) is one product
    /// of matrices, which Accelerate does quickly in a debug build too.
    public struct Bend: Sendable {
        public let indices: [UInt32]
        public let uvs: [SIMD2<Float>]
        public var count: Int { uvs.count }

        /// Vertices next to each other that follow the same two bones.
        struct Run: Sendable, Equatable {
            var bones: SIMD2<UInt8>
            var first: Int, count: Int
        }
        let runs: [Run]
        /// Eight numbers a vertex: its place by its weight on the first bone, that weight, and the same for the second bone.
        private let places: [Float]
        /// Six numbers a vertex: the way it faces by its weight on each bone.
        private let facings: [Float]

        /// A box (in the figure's frame) that every pose stays inside, bent over with an arm at full stretch too, so it need not
        /// be measured every frame: RealityKit stops drawing a mesh whose box is out of view.
        public static let reach: (min: SIMD3<Float>, max: SIMD3<Float>) = ([-4.75, -1.5, -4.75], [4.75, 6, 4.75])

        public init(_ mesh: TinyMesh) {
            func pair(_ i: Int) -> Int { Int(mesh.bones[i].x) << 8 | Int(mesh.bones[i].y) }
            let order = mesh.positions.indices.sorted { (pair($0), $0) < (pair($1), $1) }
            var place = [UInt32](repeating: 0, count: order.count)
            var runs: [Run] = [], places: [Float] = [], facings: [Float] = []
            places.reserveCapacity(order.count * 8)
            facings.reserveCapacity(order.count * 6)
            for (new, old) in order.enumerated() {
                place[old] = UInt32(new)
                if runs.last?.bones == mesh.bones[old] {
                    runs[runs.count - 1].count += 1
                } else {
                    runs.append(Run(bones: mesh.bones[old], first: new, count: 1))
                }
                for share in [mesh.weights[old], 1 - mesh.weights[old]] {
                    let p = mesh.positions[old] * share, n = mesh.normals[old] * share
                    places += [p.x, p.y, p.z, share]
                    facings += [n.x, n.y, n.z]
                }
            }
            self.runs = runs
            self.places = places
            self.facings = facings
            uvs = order.map { mesh.uvs[$0] }
            indices = mesh.indices.map { place[Int($0)] }
        }

        /// Every vertex's place in `pose`, three numbers each, into `out` (room for `count * 3`).
        public func places(in pose: Pose, into out: UnsafeMutablePointer<Float>) {
            let moves = Self.moves(pose)
            for run in runs {
                Self.multiply(places, from: run.first * 8, across: 8, by: moves[Int(run.bones.x)] + moves[Int(run.bones.y)],
                              into: out + run.first * 3, rows: run.count)
            }
        }

        /// The way every vertex faces in `pose`, three numbers each, into `out` (room for `count * 3`). Shorter
        /// than one where two bones that turn apart share a vertex, so only its direction counts.
        public func facings(in pose: Pose, into out: UnsafeMutablePointer<Float>) {
            let turns = Self.turns(pose)
            for run in runs {
                Self.multiply(facings, from: run.first * 6, across: 6, by: turns[Int(run.bones.x)] + turns[Int(run.bones.y)],
                              into: out + run.first * 3, rows: run.count)
            }
        }

        /// How each bone moves a point from the rest pose to `pose`: where it takes each axis, then where it takes the origin.
        private static func moves(_ pose: Pose) -> [[Float]] {
            Bone.allCases.map { bone in
                let origin = TinyPerson.carry([0, 0, 0], by: bone, to: pose)
                let x = TinyPerson.carry([1, 0, 0], by: bone, to: pose) - origin
                let y = TinyPerson.carry([0, 1, 0], by: bone, to: pose) - origin
                let z = TinyPerson.carry([0, 0, 1], by: bone, to: pose) - origin
                return [x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z, origin.x, origin.y, origin.z]
            }
        }

        private static func turns(_ pose: Pose) -> [[Float]] {
            Bone.allCases.map { bone in
                let turn = TinyPerson.move(bone, to: pose).rotation
                let x = turn.act([1, 0, 0]), y = turn.act([0, 1, 0]), z = turn.act([0, 0, 1])
                return [x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]
            }
        }

        /// `rows` rows of `a`, `across` numbers each, times `b` (`across` rows of three).
        private static func multiply(_ a: [Float], from: Int, across: Int, by b: [Float],
                                     into out: UnsafeMutablePointer<Float>, rows: Int) {
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    guard let a = a.baseAddress, let b = b.baseAddress else { return }
                    #if canImport(Accelerate)
                    vDSP_mmul(a + from, 1, b, 1, out, 1, vDSP_Length(rows), 3, vDSP_Length(across))
                    #else
                    for row in 0..<rows {
                        for column in 0..<3 {
                            var sum: Float = 0
                            for i in 0..<across { sum += a[from + row * across + i] * b[i * 3 + column] }
                            out[row * 3 + column] = sum
                        }
                    }
                    #endif
                }
            }
        }
    }
}
