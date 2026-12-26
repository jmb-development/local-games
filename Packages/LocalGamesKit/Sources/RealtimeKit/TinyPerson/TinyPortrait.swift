import Foundation
import GameCore
#if canImport(simd)
import simd
#endif

/// A tiny person's picture: the same head and shoulders the games draw, seen from in front and drawn here triangle by
/// triangle, with no graphics library, so the face beside a player's name is always the face of the person who plays, and a
/// test on Linux sees the very picture the phone shows.
public enum TinyPortrait {
    typealias P = SIMD3<Float>

    /// A picture with nothing behind the person: four bytes a pixel (red, green, blue and how solid, already multiplied by
    /// it), top row first.
    public struct Picture: Sendable {
        public let size: Int
        public var rgba: [UInt8]
    }

    /// Who is in the picture: everything of a look that shows in one, so two looks with the same key share a picture.
    public static func key(_ look: AvatarLook) -> String {
        "\(TinyPerson.Person(look).key)-s\(look.skin)-y\(look.eyes)-m\(look.mouth)-b\(look.brows)-c\(look.hairColor)-t\(look.shirt)-w\(look.undershirt)"
    }

    /// How the picture is framed (the figure's units): the middle of it and half its side.
    static let middle: Float = 4.02, half: Float = 1.97

    /// `look` in `colours`, `size` pixels a side.
    public static func picture(_ look: AvatarLook, _ colours: TinyPaint.Colours, size: Int) -> Picture {
        let person = TinyPerson.Person(look, isSeated: true)
        let detail: TinyPerson.Detail = size > 200 ? .close : .game
        let model = TinyPerson.model(person, detail)
        let paint = TinyPaint.bitmap(look, colours, light: model.faceLight, size: detail == .close ? 1024 : 512)
        var drive = ToyFigure.Drive()
        // Turned a little to the side, the way people sit for a picture.
        drive.look = 0.05
        let mesh = model.posed(TinyPerson.pose(drive))

        // Seen from in front, a little to the figure's left and a little above.
        let turn = Quat(angle: 0.08, axis: [0, 0, 1]) * Quat(angle: 0.20, axis: [0, 1, 0])
        let n = size * 2, scale = Float(n) / (2 * half), away: Float = 13
        let up = middle + person.lift
        var at: [P] = [], normals: [P] = []
        at.reserveCapacity(mesh.positions.count)
        normals.reserveCapacity(mesh.positions.count)
        for (p, normal) in zip(mesh.positions, mesh.normals) {
            let q = turn.act(p - P(0, up, 0)), near = away / (away - q.x)
            at.append(P(Float(n) / 2 - q.z * near * scale, Float(n) / 2 - q.y * near * scale, q.x))
            normals.append(turn.act(normal))
        }

        var depth = [Float](repeating: -.infinity, count: n * n)
        var pixels = [SIMD3<Float>](repeating: .zero, count: n * n)
        let texture = Float(paint.size)
        func colour(_ uv: SIMD2<Float>) -> P {
            // Smoothed between the four texels round it.
            let q = simd_clamp(SIMD2(uv.x, 1 - uv.y) * texture - 0.5, .zero, SIMD2(repeating: texture - 1.001))
            let x = Int(q.x), y = Int(q.y), f = q - SIMD2(Float(x), Float(y))
            func texel(_ i: Int, _ j: Int) -> P {
                let k = (j * paint.size + i) * 4
                return P(Float(paint.rgba[k]), Float(paint.rgba[k + 1]), Float(paint.rgba[k + 2])) / 255
            }
            let top = texel(x, y) * (1 - f.x) + texel(x + 1, y) * f.x
            let bottom = texel(x, y + 1) * (1 - f.x) + texel(x + 1, y + 1) * f.x
            return top * (1 - f.y) + bottom * f.y
        }
        let key = simd_normalize(P(0.62, 0.66, 0.42)), glint = simd_normalize(key + P(1, 0, 0))
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let ia = Int(mesh.indices[t]), ib = Int(mesh.indices[t + 1]), ic = Int(mesh.indices[t + 2])
            let a = at[ia], b = at[ib], c = at[ic]
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-6 else { continue }
            let x0 = max(Int(min(a.x, b.x, c.x)), 0), x1 = min(Int(max(a.x, b.x, c.x)) + 1, n - 1)
            let y0 = max(Int(min(a.y, b.y, c.y)), 0), y1 = min(Int(max(a.y, b.y, c.y)) + 1, n - 1)
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    let px = Float(x) + 0.5, py = Float(y) + 0.5
                    let wb = ((px - a.x) * (c.y - a.y) - (py - a.y) * (c.x - a.x)) / area
                    let wc = ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / area
                    let wa = 1 - wb - wc
                    guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                    let z = a.z * wa + b.z * wb + c.z * wc
                    guard z > depth[y * n + x] else { continue }
                    depth[y * n + x] = z
                    let normal = simd_normalize(normals[ia] * wa + normals[ib] * wb + normals[ic] * wc)
                    let paint = colour(mesh.uvs[ia] * wa + mesh.uvs[ib] * wb + mesh.uvs[ic] * wc)
                    // A warm key light over the viewer's left shoulder, soft light from the sky, and an edge that catches it.
                    let sun = max(simd_dot(normal, key) * 0.75 + 0.25, 0), sky = 0.5 + 0.5 * normal.y
                    let edge = pow(max(1 - max(normal.x, 0), 0), 3), shine = pow(max(simd_dot(normal, glint), 0), 26)
                    let light = P(0.64, 0.635, 0.65) + P(0.13, 0.135, 0.15) * sky + P(0.44, 0.425, 0.385) * sun
                    pixels[y * n + x] = paint * light + P(repeating: 0.10 * edge * (0.4 + sky) + 0.055 * shine)
                }
            }
        }

        // Four of those to a pixel.
        var out = Picture(size: size, rgba: [UInt8](repeating: 0, count: size * size * 4))
        for y in 0..<size {
            for x in 0..<size {
                var sum = P.zero, solid: Float = 0
                for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let k = (y * 2 + j) * n + x * 2 + i
                    if depth[k] > -.infinity {
                        sum += simd_clamp(pixels[k], .zero, P(repeating: 1))
                        solid += 1
                    }
                }
                let c = sum / 4 * 255 + 0.5, k = (y * size + x) * 4
                out.rgba[k] = UInt8(c.x); out.rgba[k + 1] = UInt8(c.y); out.rgba[k + 2] = UInt8(c.z)
                out.rgba[k + 3] = UInt8(solid / 4 * 255 + 0.5)
            }
        }
        return out
    }
}
